#include "restriction_window.h"
#include "windows_apps.h"

#include <shobjidl.h>
#include <wrl/client.h>

#include <algorithm>
#include <cwctype>
#include <iterator>
#include <unordered_map>
#include <vector>

namespace {
std::wstring Executable(DWORD pid) {
  const HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return L"";
  std::vector<wchar_t> buffer(32768);
  DWORD length = static_cast<DWORD>(buffer.size());
  const bool queried = QueryFullProcessImageNameW(process, 0, buffer.data(), &length) != FALSE;
  CloseHandle(process);
  if (!queried) return L"";
  std::wstring path(buffer.data(), length);
  std::transform(path.begin(), path.end(), path.begin(), towlower);
  const auto executable = path.substr(path.find_last_of(L"\\/") + 1);
  // Minecraft's own Java. NativeTracker.windowsExecutable must agree.
  if (executable == L"javaw.exe") {
    for (const auto* folder : {L"java-runtime-", L"jre-legacy", L"minecraft"}) {
      if (path.find(folder) != std::wstring::npos) return L"minecraft.exe";
    }
  }
  return executable;
}

bool MatchesApp(DWORD pid, const std::string& source) {
  if (source.rfind("windows:", 0) != 0 || pid == 0 || pid == GetCurrentProcessId()) return false;
  DWORD own_session = 0, target_session = 0;
  if (!ProcessIdToSessionId(GetCurrentProcessId(), &own_session) ||
      !ProcessIdToSessionId(pid, &target_session) || own_session != target_session) return false;
  const std::wstring executable = Executable(pid);
  if (executable.empty()) return false;
  if (IsProtectedWindowsApp(executable)) return false;
  const std::string expected_utf8 = source.substr(8);
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, expected_utf8.data(), static_cast<int>(expected_utf8.size()), nullptr, 0);
  if (size <= 0) return false;
  std::wstring expected(size, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, expected_utf8.data(), static_cast<int>(expected_utf8.size()), expected.data(), size);
  std::transform(expected.begin(), expected.end(), expected.begin(), towlower);
  return CompareStringOrdinal(expected.c_str(), -1, executable.c_str(), -1, TRUE) == CSTR_EQUAL;
}

struct HostedApp {
  DWORD host_pid;
  const std::string* source;
  bool found;
};

BOOL CALLBACK FindHostedApp(HWND child, LPARAM param) {
  auto* search = reinterpret_cast<HostedApp*>(param);
  DWORD child_pid = 0;
  GetWindowThreadProcessId(child, &child_pid);
  if (child_pid != 0 && child_pid != search->host_pid && MatchesApp(child_pid, *search->source)) {
    search->found = true;
    return FALSE;
  }
  return TRUE;
}

// A Store app's window sits inside ApplicationFrameHost, which owns the window in front.
bool HostsApp(HWND window, DWORD host_pid, const std::string& source) {
  if (Executable(host_pid) != L"applicationframehost.exe") return false;
  HostedApp search{host_pid, &source, false};
  EnumChildWindows(window, FindHostedApp, reinterpret_cast<LPARAM>(&search));
  return search.found;
}

struct AppWindows {
  const std::string* source;
  HWND own;
  HWND target;
  std::unordered_map<DWORD, bool> matches;
};

BOOL CALLBACK MinimizeAppWindow(HWND window, LPARAM param) {
  auto* search = reinterpret_cast<AppWindows*>(param);
  if (window == search->own || window == search->target || !IsWindowVisible(window) || IsIconic(window) ||
      GetWindow(window, GW_OWNER) || (GetWindowLongPtrW(window, GWL_EXSTYLE) & WS_EX_TOOLWINDOW)) return TRUE;
  RECT bounds{};
  if (!GetWindowRect(window, &bounds) || IsRectEmpty(&bounds)) return TRUE;
  DWORD pid = 0;
  GetWindowThreadProcessId(window, &pid);
  const auto [match, added] = search->matches.try_emplace(pid, false);
  if (added) match->second = MatchesApp(pid, *search->source);
  // Another app's window can share the frame host, so each is asked.
  if (!match->second && !HostsApp(window, pid, *search->source)) return TRUE;
  // Only asks, without waiting: an app that hangs must not hold up this thread.
  ShowWindowAsync(window, SW_SHOWMINNOACTIVE);
  return TRUE;
}

// Minimizes the other windows of the app, which could be used on another
// monitor or desktop while the cover is up.
void MinimizeOtherWindows(HWND own, HWND target, const std::string& source) {
  AppWindows search{&source, own, target, {}};
  EnumWindows(MinimizeAppWindow, reinterpret_cast<LPARAM>(&search));
}

using Microsoft::WRL::ComPtr;

// Null where Windows has no virtual desktops; then every window is on this one.
ComPtr<IVirtualDesktopManager> VirtualDesktops() {
  ComPtr<IVirtualDesktopManager> desktops;
  if (FAILED(CoCreateInstance(__uuidof(VirtualDesktopManager), nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(desktops.GetAddressOf())))) return nullptr;
  return desktops;
}

bool OnOtherDesktop(IVirtualDesktopManager* desktops, HWND window) {
  BOOL current = TRUE;
  return desktops && SUCCEEDED(desktops->IsWindowOnCurrentVirtualDesktop(window, &current)) && !current;
}

bool FocusOwned(HWND window) {
  const DWORD current = GetCurrentThreadId();
  const DWORD foreground = GetWindowThreadProcessId(GetForegroundWindow(), nullptr);
  const bool attached = foreground && foreground != current && AttachThreadInput(current, foreground, TRUE);
  BringWindowToTop(window);
  SetForegroundWindow(window);
  if (attached) AttachThreadInput(current, foreground, FALSE);
  return GetForegroundWindow() == window;
}
}  // namespace

RestrictionWindow::~RestrictionWindow() { Dismiss(); }

std::string RestrictionWindow::Present(DWORD pid, const std::string& source) {
  HWND foreground = GetForegroundWindow();
  DWORD actual = 0;
  GetWindowThreadProcessId(foreground, &actual);
  if (actual != pid || !(MatchesApp(pid, source) || HostsApp(foreground, pid, source))) {
    return "stale";
  }
  HWND root_owner = GetAncestor(foreground, GA_ROOTOWNER);
  DWORD owner_pid = 0;
  if (root_owner) GetWindowThreadProcessId(root_owner, &owner_pid);
  const HWND target = (root_owner && owner_pid == pid)
                          ? root_owner
                          : GetAncestor(foreground, GA_ROOT);
  if (!target) return "stale";
  MONITORINFO display{sizeof(MONITORINFO)};
  if (!GetMonitorInfoW(MonitorFromWindow(target, MONITOR_DEFAULTTONEAREST), &display)) return "refused";
  // Before the app is minimized and before Grindset is shown or focused: either
  // would otherwise switch to the desktop Grindset is on.
  const auto desktops = VirtualDesktops();
  if (OnOtherDesktop(desktops.Get(), window_)) {
    GUID desktop{};
    if (SUCCEEDED(desktops->GetWindowDesktopId(target, &desktop))) desktops->MoveWindowToDesktop(window_, desktop);
  }
  bool hidden = IsIconic(target) != FALSE || IsWindowVisible(target) == FALSE;
  // Windows (UIPI) drops every request to minimize an app that runs as
  // administrator, unless Grindset does too. Such an app is only covered:
  // waiting for it would just hold up this thread.
  if (CanSendInputToProcess(pid)) {
    if (!hidden) {
      DWORD_PTR ignored = 0;
      SendMessageTimeoutW(target, WM_SYSCOMMAND, SC_MINIMIZE, 0,
                          SMTO_ABORTIFHUNG | SMTO_BLOCK, 200, &ignored);
      hidden = IsIconic(target) != FALSE || IsWindowVisible(target) == FALSE;
    }
    if (!hidden) {
      ShowWindowAsync(target, SW_MINIMIZE);
      for (int i = 0; i < 15 && !hidden; ++i) {
        Sleep(10);
        hidden = IsIconic(target) != FALSE || IsWindowVisible(target) == FALSE;
      }
    }
    MinimizeOtherWindows(window_, target, source);
  }
  target_ = target;
  if (!active_) {
    was_visible_ = IsWindowVisible(window_) != FALSE;
    was_minimized_ = IsIconic(window_) != FALSE;
    if (was_minimized_) ShowWindow(window_, SW_RESTORE);
    placement_.length = sizeof(WINDOWPLACEMENT);
    GetWindowPlacement(window_, &placement_);
    style_ = GetWindowLongPtrW(window_, GWL_STYLE);
    ex_style_ = GetWindowLongPtrW(window_, GWL_EXSTYLE);
    GetWindowRect(window_, &bounds_);
  }
  monitor_ = display.rcMonitor;
  active_ = true;
  SetWindowLongPtrW(window_, GWL_STYLE,
      (style_ & ~(WS_OVERLAPPEDWINDOW | WS_MINIMIZE | WS_MAXIMIZE)) | WS_POPUP);
  CoverMonitor();
  if (OnOtherDesktop(desktops.Get(), window_)) {
    // Moving it failed. Windows shows a window that was hidden on this desktop.
    positioning_ = true;
    ShowWindow(window_, SW_HIDE);
    positioning_ = false;
    CoverMonitor();
    if (OnOtherDesktop(desktops.Get(), window_)) {
      // Focusing it now would switch desktops, and it covers nothing here.
      Dismiss();
      return hidden ? "minimized" : "refused";
    }
  }
  RECT covered{};
  const bool covers_monitor = GetWindowRect(window_, &covered) && EqualRect(&covered, &monitor_);
  const bool focused = FocusOwned(window_);
  if (!covers_monitor || (hidden && !focused)) {
    Dismiss();
    return hidden ? "minimized" : "refused";
  }
  // Shown but not focused (an elevated app): the cover stays up, and the next
  // tick presents again while the app is in front, retrying focus.
  return "shown";
}

void RestrictionWindow::CoverMonitor() {
  if (!active_ || positioning_) return;
  positioning_ = true;
  const int width = monitor_.right - monitor_.left;
  const int height = monitor_.bottom - monitor_.top;
  if (!IsWindowVisible(window_)) ShowWindow(window_, SW_SHOW);
  SetWindowPos(window_, HWND_TOPMOST, monitor_.left, monitor_.top, width, height,
               SWP_FRAMECHANGED | SWP_SHOWWINDOW);
  // Crossing to a monitor with another DPI can adjust size once; re-pin to the monitor rect.
  RECT covered{};
  if (!GetWindowRect(window_, &covered) || !EqualRect(&covered, &monitor_)) {
    SetWindowPos(window_, HWND_TOPMOST, monitor_.left, monitor_.top, width, height,
                 SWP_FRAMECHANGED | SWP_SHOWWINDOW);
  }
  positioning_ = false;
}

void RestrictionWindow::Dismiss() {
  if (!active_) return;
  active_ = false;
  const HWND z_order = (ex_style_ & WS_EX_TOPMOST) ? HWND_TOPMOST : HWND_NOTOPMOST;
  auto restore_bounds = [&](UINT flags) {
    const int width = bounds_.right - bounds_.left;
    const int height = bounds_.bottom - bounds_.top;
    SetWindowPos(window_, z_order, bounds_.left, bounds_.top, width, height, flags);
    RECT restored{};
    if (!GetWindowRect(window_, &restored) || !EqualRect(&restored, &bounds_)) {
      SetWindowPos(window_, z_order, bounds_.left, bounds_.top, width, height, flags);
    }
  };
  if (!was_visible_) {
    ShowWindow(window_, SW_HIDE);
    SetWindowLongPtrW(window_, GWL_STYLE, style_ & ~WS_VISIBLE);
    SetWindowLongPtrW(window_, GWL_EXSTYLE, ex_style_);
    auto placement = placement_;
    placement.showCmd = SW_HIDE;
    SetWindowPlacement(window_, &placement);
    restore_bounds(SWP_FRAMECHANGED | SWP_NOACTIVATE | SWP_HIDEWINDOW);
    return;
  }
  SetWindowLongPtrW(window_, GWL_STYLE, style_);
  SetWindowLongPtrW(window_, GWL_EXSTYLE, ex_style_);
  if (placement_.showCmd == SW_SHOWMAXIMIZED) {
    SetWindowPlacement(window_, &placement_);
    if (!IsZoomed(window_)) SetWindowPlacement(window_, &placement_);
    SetWindowPos(window_, z_order, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED | SWP_NOACTIVATE);
    if (was_minimized_) ShowWindow(window_, SW_SHOWMINNOACTIVE);
    return;
  }
  auto placement = placement_;
  placement.showCmd = SW_SHOWNOACTIVATE;
  SetWindowPlacement(window_, &placement);
  if (!MonitorFromRect(&bounds_, MONITOR_DEFAULTTONULL)) {
    MONITORINFO display{sizeof(MONITORINFO)};
    if (GetMonitorInfoW(MonitorFromRect(&bounds_, MONITOR_DEFAULTTONEAREST), &display)) {
      OffsetRect(&bounds_, display.rcWork.left - bounds_.left, display.rcWork.top - bounds_.top);
    }
  }
  restore_bounds(SWP_FRAMECHANGED | SWP_NOACTIVATE);
  if (was_minimized_) ShowWindow(window_, SW_SHOWMINNOACTIVE);
}

std::optional<LRESULT> RestrictionWindow::HandleMessage(UINT message, WPARAM wparam, LPARAM lparam) {
  if (!active_) return std::nullopt;
  if (message == WM_DPICHANGED) {
    // Keep the physical monitor rect instead of letting Win32Window restore a normal scaled frame.
    CoverMonitor();
    return 0;
  }
  if (message == WM_DISPLAYCHANGE) {
    MONITORINFO display{sizeof(MONITORINFO)};
    if (GetMonitorInfoW(MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST), &display)) {
      monitor_ = display.rcMonitor;
      CoverMonitor();
    }
  }
  if (message == WM_CLOSE) return 0;
  if (message == WM_SYSCOMMAND) {
    const auto command = wparam & 0xfff0;
    if (command == SC_CLOSE || command == SC_MINIMIZE || command == SC_MOVE ||
        command == SC_SIZE || command == SC_MAXIMIZE || command == SC_RESTORE) return 0;
  }
  if (message == WM_WINDOWPOSCHANGING && !positioning_) {
    auto* position = reinterpret_cast<WINDOWPOS*>(lparam);
    position->x = monitor_.left;
    position->y = monitor_.top;
    position->cx = monitor_.right - monitor_.left;
    position->cy = monitor_.bottom - monitor_.top;
    position->hwndInsertAfter = HWND_TOPMOST;
    position->flags &= ~(SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_HIDEWINDOW);
    position->flags |= SWP_SHOWWINDOW;
  }
  if (message == WM_GETMINMAXINFO) {
    auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
    limits->ptMinTrackSize = {monitor_.right - monitor_.left, monitor_.bottom - monitor_.top};
    limits->ptMaxTrackSize = limits->ptMinTrackSize;
    return 0;
  }
  if (message == WM_SIZE && wparam == SIZE_MINIMIZED && !positioning_) {
    positioning_ = true;
    ShowWindow(window_, SW_RESTORE);
    positioning_ = false;
    CoverMonitor();
  }
  return std::nullopt;
}
