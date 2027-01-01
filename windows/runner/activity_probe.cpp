#include "activity_probe.h"
#include "address_text.h"
#include "app_processes.h"
#include "windows_apps.h"

#include <windows.h>
#include <appmodel.h>
#include <audiopolicy.h>
#include <mmdeviceapi.h>
#include <tlhelp32.h>
#include <uiautomation.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Media.Control.h>
#include <flutter/standard_method_codec.h>
#include <algorithm>
#include <condition_variable>
#include <cstdint>
#include <cwctype>
#include <deque>
#include <iterator>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <unordered_map>
#include <vector>
#include <thread>

using MediaManager = winrt::Windows::Media::Control::GlobalSystemMediaTransportControlsSessionManager;
using PlaybackStatus = winrt::Windows::Media::Control::GlobalSystemMediaTransportControlsSessionPlaybackStatus;

struct PendingActivity {
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result;
  flutter::EncodableMap payload;
  HWND target_window = nullptr;
  DWORD pid = 0;
};

// What a browser's address bar says about the tab in front.
struct BarReading {
  // The site; empty when no website is open, unset when the bar can't tell.
  std::optional<std::string> host;
  // Another address is being typed, so the site may not be in front any more.
  bool typing = false;
  // When the bar's text last changed, by GetTickCount64.
  ULONGLONG typed_at = 0;
};

struct ActivityProbeState {
  std::mutex mutex;
  std::condition_variable bar_cv;
  MediaManager manager{nullptr};
  bool alive = true;
  uint64_t next_id = 1;
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> catalog_result;
  std::optional<flutter::EncodableList> catalog_apps;
  // Finished icon lookups, answered on the UI thread; results stay owned here.
  std::unordered_map<uint64_t, std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>> pending_details;
  std::vector<std::pair<uint64_t, flutter::EncodableMap>> details;
  // Async UIA address-bar reads run on a single MTA worker thread.
  bool bar_started = false;
  bool bar_busy = false;
  HWND bar_request_window = nullptr;
  uint64_t bar_request_id = 0;
  HWND bar_host_window = nullptr;
  DWORD bar_pid = 0;
  bool bar_forget = false;
  BarReading cached_reading;
  HWND cached_window = nullptr;
  std::unordered_map<uint64_t, PendingActivity> pending_activity;
  std::vector<std::pair<uint64_t, BarReading>> ready_readings;
};

namespace {
ProcessInfo DescribeProcess(DWORD pid, DWORD parent) {
  ProcessInfo info{pid, parent};
  const HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return info;
  FILETIME created{}, exited{}, kernel{}, user{};
  if (GetProcessTimes(process, &created, &exited, &kernel, &user)) {
    info.started = (static_cast<uint64_t>(created.dwHighDateTime) << 32) | created.dwLowDateTime;
  }
  wchar_t image[32768];
  DWORD image_size = static_cast<DWORD>(std::size(image));
  if (QueryFullProcessImageNameW(process, 0, image, &image_size)) info.executable.assign(image, image_size);
  CloseHandle(process);
  return info;
}

// Whether one of [others] is a helper process of the app whose main process is
// [pid]. Only they and their ancestors are opened.
bool AnyBelongsToApp(const std::set<DWORD>& others, DWORD pid) {
  const HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return false;
  std::unordered_map<DWORD, DWORD> parents;
  PROCESSENTRY32W entry{sizeof(entry)};
  for (BOOL more = Process32FirstW(snapshot, &entry); more; more = Process32NextW(snapshot, &entry)) {
    parents[entry.th32ProcessID] = entry.th32ParentProcessID;
  }
  CloseHandle(snapshot);
  std::vector<ProcessInfo> processes;
  std::set<DWORD> described;
  for (DWORD current : others) {
    for (auto found = parents.find(current); found != parents.end() && described.insert(current).second;
         found = parents.find(current)) {
      processes.push_back(DescribeProcess(current, found->second));
      if (current == pid) break;
      current = found->second;
    }
  }
  const auto app = AppProcesses(processes, pid);
  return std::any_of(others.begin(), others.end(), [&](DWORD other) { return app.count(other) != 0; });
}

bool HasActiveAudio(DWORD pid) {
  winrt::com_ptr<IMMDeviceEnumerator> devices;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                              __uuidof(IMMDeviceEnumerator), devices.put_void()))) return false;
  winrt::com_ptr<IMMDeviceCollection> endpoints;
  if (FAILED(devices->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, endpoints.put()))) return false;
  UINT count = 0;
  endpoints->GetCount(&count);
  std::set<DWORD> others;
  for (UINT i = 0; i < count; ++i) {
    winrt::com_ptr<IMMDevice> endpoint;
    winrt::com_ptr<IAudioSessionManager2> manager;
    winrt::com_ptr<IAudioSessionEnumerator> sessions;
    if (FAILED(endpoints->Item(i, endpoint.put())) ||
        FAILED(endpoint->Activate(__uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr, manager.put_void())) ||
        FAILED(manager->GetSessionEnumerator(sessions.put()))) continue;
    int session_count = 0;
    sessions->GetCount(&session_count);
    for (int n = 0; n < session_count; ++n) {
      winrt::com_ptr<IAudioSessionControl> session;
      if (FAILED(sessions->GetSession(n, session.put()))) continue;
      auto detail = session.try_as<IAudioSessionControl2>();
      if (!detail) continue;
      DWORD owner = 0;
      AudioSessionState status = AudioSessionStateInactive;
      if (detail->GetProcessId(&owner) != S_OK || owner == 0 ||
          FAILED(session->GetState(&status)) || status != AudioSessionStateActive) continue;
      if (owner == pid) return true;
      others.insert(owner);
    }
  }
  return !others.empty() && AnyBelongsToApp(others, pid);
}

bool IsPlaying(const MediaManager& manager, DWORD pid) {
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return false;
  std::wstring app_id;
  UINT length = 0;
  if (GetApplicationUserModelId(process, &length, nullptr) == ERROR_INSUFFICIENT_BUFFER && length < 4096) {
    std::vector<wchar_t> buffer(length);
    if (GetApplicationUserModelId(process, &length, buffer.data()) == ERROR_SUCCESS) app_id = Lower(buffer.data());
  }
  wchar_t image[32768];
  DWORD image_size = static_cast<DWORD>(std::size(image));
  std::wstring executable;
  if (QueryFullProcessImageNameW(process, 0, image, &image_size)) {
    executable = Lower(std::wstring(image, image_size));
    executable = executable.substr(executable.find_last_of(L"\\/") + 1);
  }
  CloseHandle(process);
  const auto stem = executable.substr(0, executable.rfind(L'.'));
  // Do not query media properties, titles, artist names or artwork.
  for (const auto& session : manager.GetSessions()) {
    const auto owner = Lower(session.SourceAppUserModelId().c_str());
    if ((!app_id.empty() && owner == app_id) || owner == executable || owner == stem) {
      const auto info = session.GetPlaybackInfo();
      if (info && info.PlaybackStatus() == PlaybackStatus::Playing) return true;
    }
  }
  return false;
}
// The site open in a browser window, read from its address bar through UI
// Automation, for when the Grindset extension is not running there. Only the
// host is kept: paths, queries and page content are never returned.
// Chromium browsers name the bar's class OmniboxViewViews; Firefox-based ones
// give it the id urlbar-input.
struct AddressBar {
  winrt::com_ptr<IUIAutomation> automation;
  HWND window = nullptr;
  DWORD pid = 0;
  winrt::com_ptr<IUIAutomationElement> bar;
  ULONGLONG searched_at = 0;
  // As in BarReading.
  std::optional<std::wstring> host;
  bool typing = false;
  ULONGLONG typed_at = 0;
  // The text while the bar has the keyboard focus, to notice typing.
  std::optional<std::wstring> focused_text;
  // The text the pages were last asked about while the bar had no focus.
  std::optional<std::wstring> checked_text;
  // When the pages were last asked for their addresses.
  ULONGLONG looked_at = 0;
};

enum class BrowserEngine { kUnknown, kChromium, kGecko };

// By window class, so browsers based on Chromium or Firefox need no list.
BrowserEngine EngineForWindow(HWND window) {
  wchar_t name[64]{};
  GetClassNameW(window, name, static_cast<int>(std::size(name)));
  if (wcscmp(name, L"MozillaWindowClass") == 0) return BrowserEngine::kGecko;
  if (wcsncmp(name, L"Chrome_WidgetWin_", 17) == 0) return BrowserEngine::kChromium;
  return BrowserEngine::kUnknown;
}

bool MatchesAddressBar(IUIAutomationElement* element, BrowserEngine engine) {
  BSTR value = nullptr;
  const HRESULT hr = engine == BrowserEngine::kChromium
                         ? element->get_CurrentClassName(&value)
                         : element->get_CurrentAutomationId(&value);
  if (FAILED(hr) || !value) {
    if (value) SysFreeString(value);
    return false;
  }
  const wchar_t* expected = engine == BrowserEngine::kChromium ? L"OmniboxViewViews" : L"urlbar-input";
  const bool matched = CompareStringOrdinal(value, -1, expected, -1, FALSE) == CSTR_EQUAL;
  SysFreeString(value);
  return matched;
}

// Visits the browser's own elements, never those inside a page, until [visit]
// returns true.
template <typename Visit>
void WalkBrowser(IUIAutomation* automation, HWND window, Visit visit) {
  winrt::com_ptr<IUIAutomationElement> root;
  winrt::com_ptr<IUIAutomationTreeWalker> walker;
  if (FAILED(automation->ElementFromHandle(window, root.put())) || !root ||
      FAILED(automation->get_ControlViewWalker(walker.put())) || !walker) {
    return;
  }
  constexpr int kMaxNodes = 2048;
  constexpr int kMaxDepth = 24;
  std::deque<std::pair<winrt::com_ptr<IUIAutomationElement>, int>> queue;
  queue.emplace_back(std::move(root), 0);
  int visited = 0;
  while (!queue.empty() && visited < kMaxNodes) {
    auto [element, depth] = std::move(queue.front());
    queue.pop_front();
    ++visited;
    CONTROLTYPEID type = 0;
    if (FAILED(element->get_CurrentControlType(&type))) continue;
    if (visit(element, type)) return;
    if (type == UIA_DocumentControlTypeId || depth >= kMaxDepth) continue;
    winrt::com_ptr<IUIAutomationElement> child;
    if (FAILED(walker->GetFirstChildElement(element.get(), child.put()))) continue;
    while (child && visited + static_cast<int>(queue.size()) < kMaxNodes) {
      queue.emplace_back(child, depth + 1);
      winrt::com_ptr<IUIAutomationElement> next;
      if (FAILED(walker->GetNextSiblingElement(child.get(), next.put()))) break;
      child = std::move(next);
    }
  }
}

winrt::com_ptr<IUIAutomationElement> FindAddressBar(IUIAutomation* automation, HWND window, BrowserEngine engine) {
  winrt::com_ptr<IUIAutomationElement> found;
  if (engine == BrowserEngine::kUnknown) return found;
  WalkBrowser(automation, window, [&](const auto& element, CONTROLTYPEID type) {
    if ((type != UIA_EditControlTypeId && type != UIA_ComboBoxControlTypeId) ||
        !MatchesAddressBar(element.get(), engine)) return false;
    found = element;
    return true;
  });
  return found;
}

// Whether the browser shows [page] in its side panel or sidebar.
bool InSidePanel(IUIAutomation* automation, IUIAutomationElement* page) {
  winrt::com_ptr<IUIAutomationTreeWalker> walker;
  if (FAILED(automation->get_ControlViewWalker(walker.put())) || !walker) return false;
  winrt::com_ptr<IUIAutomationElement> element;
  element.copy_from(page);
  for (int depth = 0; depth < 24; ++depth) {
    winrt::com_ptr<IUIAutomationElement> parent;
    if (FAILED(walker->GetParentElement(element.get(), parent.put())) || !parent) return false;
    element = std::move(parent);
    std::wstring names;
    BSTR name = nullptr;
    if (SUCCEEDED(element->get_CurrentClassName(&name)) && name) names = name;
    SysFreeString(name);
    name = nullptr;
    if (SUCCEEDED(element->get_CurrentAutomationId(&name)) && name) names += L' ' + std::wstring(name);
    SysFreeString(name);
    names = Lower(names);
    if (names.find(L"sidepanel") != std::wstring::npos || names.find(L"sidebar-box") != std::wstring::npos) return true;
  }
  return false;
}

// The addresses the pages on screen give themselves: usually one, more with a
// split view. Only SiteOnPage sees them.
std::vector<std::wstring> PageAddresses(IUIAutomation* automation, HWND window) {
  std::vector<PageView> pages;
  std::vector<winrt::com_ptr<IUIAutomationElement>> elements;
  WalkBrowser(automation, window, [&](const auto& element, CONTROLTYPEID type) {
    if (type != UIA_DocumentControlTypeId) return false;
    // Zen lists the pages of tabs in the background too.
    BOOL hidden = FALSE;
    if (FAILED(element->get_CurrentIsOffscreen(&hidden)) || hidden) return false;
    VARIANT value{};
    if (SUCCEEDED(element->GetCurrentPropertyValue(UIA_ValueValuePropertyId, &value)) &&
        value.vt == VT_BSTR && value.bstrVal && *value.bstrVal) {
      RECT bounds{};
      PageView page{value.bstrVal};
      if (SUCCEEDED(element->get_CurrentBoundingRectangle(&bounds))) {
        page.area = static_cast<long long>(bounds.right - bounds.left) * (bounds.bottom - bounds.top);
      }
      pages.push_back(std::move(page));
      elements.push_back(element);
    }
    VariantClear(&value);
    return false;
  });
  if (pages.size() > 1) {
    for (size_t i = 0; i < pages.size(); ++i) pages[i].panel = InSidePanel(automation, elements[i].get());
  }
  return TabPages(pages);
}

// Asking the pages is slow, so while nothing changes they are asked this often.
constexpr ULONGLONG kLookAgainMs = 3000;

// A window without a readable bar, as in full screen, an installed web app or
// a popup: its pages alone say which site is open.
void ReadPagesOnly(AddressBar& state, HWND window, BrowserEngine engine, ULONGLONG now) {
  state.focused_text.reset();
  state.checked_text.reset();
  if (engine == BrowserEngine::kUnknown) {
    state.host.reset();
    return;
  }
  if (state.host && now - state.looked_at < kLookAgainMs) return;
  state.looked_at = now;
  state.host = SiteOnPage(std::nullopt, state.host, PageAddresses(state.automation.get(), window));
}

void ReadAddressBar(AddressBar& state, HWND window) {
  state.typing = false;
  if (!state.automation &&
      FAILED(CoCreateInstance(__uuidof(CUIAutomation), nullptr, CLSCTX_INPROC_SERVER,
                              __uuidof(IUIAutomation), state.automation.put_void()))) return;
  DWORD pid = 0;
  if (window) GetWindowThreadProcessId(window, &pid);
  const auto now = GetTickCount64();
  if (window != state.window || pid != state.pid) {
    state = AddressBar{state.automation, window, pid};
  }
  const auto engine = EngineForWindow(window);
  // Zen rebuilds its bar when Ctrl+T opens it, and the old one stays empty.
  if (state.bar && !MatchesAddressBar(state.bar.get(), engine)) {
    state.bar = nullptr;
    state.searched_at = 0;
  }
  if (!state.bar && now - state.searched_at >= 5000) {
    state.searched_at = now;
    state.bar = FindAddressBar(state.automation.get(), window, engine);
  }
  if (!state.bar) {
    ReadPagesOnly(state, window, engine, now);
    return;
  }
  VARIANT focused{};
  if (FAILED(state.bar->GetCurrentPropertyValue(UIA_HasKeyboardFocusPropertyId, &focused))) {
    state.bar = nullptr;
    ReadPagesOnly(state, window, engine, now);
    return;
  }
  const bool has_focus = focused.vt == VT_BOOL && focused.boolVal == VARIANT_TRUE;
  VariantClear(&focused);
  VARIANT value{};
  if (FAILED(state.bar->GetCurrentPropertyValue(UIA_ValueValuePropertyId, &value))) {
    state.bar = nullptr;
    ReadPagesOnly(state, window, engine, now);
    return;
  }
  const std::wstring text = value.vt == VT_BSTR && value.bstrVal ? value.bstrVal : L"";
  VariantClear(&value);
  const auto shown = HostOf(text);
  if (!has_focus) {
    state.focused_text.reset();
    // An address typed there and left behind looks like an open site, also like
    // the one in the tab before, so the page is asked now and then too.
    if (!shown || !state.host || !SameSite(*shown, *state.host) || state.checked_text != text ||
        now - state.looked_at >= kLookAgainMs) {
      state.checked_text = text;
      state.looked_at = now;
      state.host = SiteOnPage(shown, state.host, PageAddresses(state.automation.get(), window));
    }
    return;
  }
  state.checked_text.reset();
  const bool changed = !state.focused_text || *state.focused_text != text;
  if (changed) {
    state.focused_text = text;
    state.typed_at = now;
  }
  const bool typed = now - state.typed_at < kTypingGraceMs;
  std::vector<std::wstring> pages;
  if (text.empty() || !typed) {
    // A bar left focused on a new tab is asked now and then; a site about to be
    // closed or counted, every time.
    const bool on_site = !state.host || !state.host->empty();
    if (!changed && !on_site && now - state.looked_at < kLookAgainMs) return;
    state.looked_at = now;
    pages = PageAddresses(state.automation.get(), window);
  }
  const auto read = ReadFocusedBar(text, state.host, pages, typed);
  state.host = read.site;
  state.typing = read.typing;
}

std::string Utf8(const std::wstring& text) {
  if (text.empty()) return "";
  const int size = WideCharToMultiByte(CP_UTF8, 0, text.c_str(), static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
  std::string result(size, '\0');
  WideCharToMultiByte(CP_UTF8, 0, text.c_str(), static_cast<int>(text.size()), result.data(), size, nullptr, nullptr);
  return result;
}

void AddReading(flutter::EncodableMap& payload, const BarReading& reading) {
  payload[flutter::EncodableValue("host")] =
      reading.host ? flutter::EncodableValue(*reading.host) : flutter::EncodableValue();
  payload[flutter::EncodableValue("typing")] = flutter::EncodableValue(reading.typing);
  // Worked out now: a reading from before, kept while the bar can't be read,
  // must not look like typing that goes on.
  payload[flutter::EncodableValue("typingIdleMs")] =
      flutter::EncodableValue(static_cast<int64_t>(reading.typing ? GetTickCount64() - reading.typed_at : 0));
}

constexpr UINT kForegroundChanged = WM_APP + 173;
constexpr UINT kCatalogReady = WM_APP + 174;
constexpr UINT kDetailsReady = WM_APP + 175;
constexpr UINT kActivityReady = WM_APP + 176;

void RunAddressBarWorker(std::shared_ptr<ActivityProbeState> state) {
  const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  {
    AddressBar address_bar;
    while (true) {
      HWND target = nullptr;
      HWND host = nullptr;
      uint64_t request_id = 0;
      {
        std::unique_lock<std::mutex> lock(state->mutex);
        state->bar_cv.wait(lock, [&] {
          return !state->alive || state->bar_request_id != 0;
        });
        if (!state->alive) break;
        target = state->bar_request_window;
        host = state->bar_host_window;
        request_id = state->bar_request_id;
        state->bar_request_id = 0;
        state->bar_request_window = nullptr;
        state->bar_busy = true;
        if (state->bar_forget) address_bar.host.reset();
        state->bar_forget = false;
      }
      BarReading reading;
      try {
        if (SUCCEEDED(com) || com == RPC_E_CHANGED_MODE) {
          ReadAddressBar(address_bar, target);
          if (address_bar.host) reading.host = Utf8(*address_bar.host);
          reading.typing = address_bar.typing;
          reading.typed_at = address_bar.typed_at;
        }
      } catch (...) {
        reading = {};
      }
      {
        const std::lock_guard<std::mutex> guard(state->mutex);
        state->bar_busy = false;
        if (!state->alive) break;
        state->cached_window = target;
        state->cached_reading = reading;
        state->ready_readings.emplace_back(request_id, std::move(reading));
        PostMessageW(host, kActivityReady, 0, 0);
      }
    }
  }
  if (SUCCEEDED(com)) CoUninitialize();
}
// OUTOFCONTEXT callbacks are delivered on the registering UI thread. The runner
// owns exactly one Flutter window per process; no other-app titles are queried.
HWND foreground_notification_window = nullptr;
void CALLBACK ForegroundChanged(HWINEVENTHOOK, DWORD, HWND, LONG, LONG, DWORD, DWORD) {
  if (foreground_notification_window) PostMessageW(foreground_notification_window, kForegroundChanged, 0, 0);
}
}  // namespace

ActivityProbe::ActivityProbe(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window), restriction_(window), state_(std::make_shared<ActivityProbeState>()),
      channel_(std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "app.grindset/windows", &flutter::StandardMethodCodec::GetInstance())) {
  const auto state = state_;
  try {
    MediaManager::RequestAsync().Completed([state](const auto& request, const auto status) {
      if (status != winrt::Windows::Foundation::AsyncStatus::Completed) return;
      try {
        const auto manager = request.GetResults();
        const std::lock_guard<std::mutex> guard(state->mutex);
        if (state->alive) state->manager = manager;
      } catch (const winrt::hresult_error&) { /* Conservative idle behavior if unavailable. */ }
    });
  } catch (const winrt::hresult_error&) { /* Older Windows or denied media capability. */ }
  channel_->SetMethodCallHandler([this, state](const auto& call, auto result) {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (call.method_name() == "listWindowsApps") {
      {
        const std::lock_guard<std::mutex> guard(state->mutex);
        if (state->catalog_result) { result->Error("APP_SCAN_BUSY", "An app scan is already running."); return; }
        state->catalog_result = std::move(result);
      }
      const HWND host = window_;
      std::thread([state, host]() {
        std::optional<flutter::EncodableList> apps;
        try { apps = ListWindowsApps(); } catch (...) { /* Report on the UI thread. */ }
        const std::lock_guard<std::mutex> guard(state->mutex);
        if (!state->alive) return;
        state->catalog_apps = std::move(apps);
        PostMessageW(host, kCatalogReady, 0, 0);
      }).detach();
      return;
    }
    if (call.method_name() == "appDetails") {
      const auto it = args ? args->find(flutter::EncodableValue("executables")) : flutter::EncodableMap::const_iterator{};
      const auto* list = args && it != args->end() ? std::get_if<flutter::EncodableList>(&it->second) : nullptr;
      if (!list || list->size() > 32) { result->Error("INVALID_APPS", "Up to 32 executable names are required."); return; }
      std::vector<std::string> executables;
      for (const auto& value : *list) {
        if (const auto* name = std::get_if<std::string>(&value)) executables.push_back(*name);
      }
      const HWND host = window_;
      uint64_t request_id = 0;
      {
        const std::lock_guard<std::mutex> guard(state->mutex);
        request_id = state->next_id++;
        state->pending_details.emplace(request_id, std::move(result));
      }
      std::thread([state, host, request_id, executables = std::move(executables)]() {
        flutter::EncodableMap details;
        try { details = WindowsAppDetails(executables); } catch (...) { /* Unknown apps keep letter icons. */ }
        const std::lock_guard<std::mutex> guard(state->mutex);
        if (!state->alive) return;
        state->details.emplace_back(request_id, std::move(details));
        PostMessageW(host, kDetailsReady, 0, 0);
      }).detach();
      return;
    }
    if (call.method_name() == "describeWindowsApp") {
      if (!args) { result->Error("INVALID_APP", "Choose an executable."); return; }
      const auto it = args->find(flutter::EncodableValue("path"));
      const auto* path = it == args->end() ? nullptr : std::get_if<std::string>(&it->second);
      if (!path) { result->Error("INVALID_APP", "Choose an executable."); return; }
      result->Success(DescribeWindowsApp(*path));
      return;
    }
    if (call.method_name() == "setForegroundWatch") {
      const auto it = args ? args->find(flutter::EncodableValue("enabled")) : flutter::EncodableMap::const_iterator{};
      const auto* enabled = args && it != args->end() ? std::get_if<bool>(&it->second) : nullptr;
      if (!enabled) { result->Error("INVALID_WATCH", "An enabled flag is required."); return; }
      result->Success(flutter::EncodableValue(SetForegroundWatch(*enabled)));
      return;
    }
    if (call.method_name() == "setStudyHotkey") {
      const auto it = args ? args->find(flutter::EncodableValue("enabled")) : flutter::EncodableMap::const_iterator{};
      const auto* enabled = args && it != args->end() ? std::get_if<bool>(&it->second) : nullptr;
      if (!enabled) { result->Error("INVALID_HOTKEY", "An enabled flag is required."); return; }
      result->Success(flutter::EncodableValue(SetStudyHotkey(*enabled)));
      return;
    }
    if (call.method_name() == "dismissRestriction") {
      restriction_.Dismiss();
      result->Success();
      return;
    }
    if (call.method_name() == "presentRestriction") {
      if (!args) { result->Error("INVALID_APP", "A selected app is required."); return; }
      const auto source_it = args->find(flutter::EncodableValue("source"));
      const auto* source = source_it == args->end() ? nullptr : std::get_if<std::string>(&source_it->second);
      if (!source) { result->Error("INVALID_APP", "An app source is required."); return; }
      const auto pid_it = args->find(flutter::EncodableValue("pid"));
      DWORD pid = 0;
      if (pid_it != args->end()) {
        if (const auto* value = std::get_if<int32_t>(&pid_it->second)) pid = static_cast<DWORD>(*value);
        if (const auto* value = std::get_if<int64_t>(&pid_it->second)) pid = static_cast<DWORD>(*value);
      }
      const auto status = restriction_.Present(pid, *source);
      if (status == "refused") { result->Error("RESTRICTION_REFUSED", "Windows could not minimize the selected app. It has not been locked."); return; }
      result->Success(flutter::EncodableValue(status));
      return;
    }
    if (call.method_name() == "closeTab") {
      DWORD pid = 0;
      if (args) {
        const auto it = args->find(flutter::EncodableValue("pid"));
        if (it != args->end()) {
          if (const auto* pid32 = std::get_if<int32_t>(&it->second)) pid = static_cast<DWORD>(*pid32);
          if (const auto* pid64 = std::get_if<int64_t>(&it->second)) pid = static_cast<DWORD>(*pid64);
        }
      }
      const HWND target_window = GetForegroundWindow();
      DWORD foreground = 0;
      if (target_window) GetWindowThreadProcessId(target_window, &foreground);
      if (pid == 0 || pid != foreground || !CanSendInputToProcess(pid)) {
        result->Success(flutter::EncodableValue(false));
        return;
      }
      std::vector<INPUT> keys;
      auto push = [&](WORD vk, DWORD flags = 0) {
        INPUT in{};
        in.type = INPUT_KEYBOARD;
        in.ki.wVk = vk;
        in.ki.dwFlags = flags;
        keys.push_back(in);
      };
      constexpr WORD mods[] = {VK_LSHIFT, VK_RSHIFT, VK_LMENU, VK_RMENU, VK_LWIN, VK_RWIN};
      for (const WORD mod : mods) {
        if (GetAsyncKeyState(mod) & 0x8000) push(mod, KEYEVENTF_KEYUP);
      }
      push(VK_CONTROL);
      push('W');
      push('W', KEYEVENTF_KEYUP);
      push(VK_CONTROL, KEYEVENTF_KEYUP);
      DWORD current_pid = 0;
      const HWND current_window = GetForegroundWindow();
      if (current_window) GetWindowThreadProcessId(current_window, &current_pid);
      if (current_window != target_window || current_pid != pid) {
        result->Success(flutter::EncodableValue(false));
        return;
      }
      const UINT count = static_cast<UINT>(keys.size());
      result->Success(flutter::EncodableValue(SendInput(count, keys.data(), sizeof(INPUT)) == count));
      return;
    }
    if (call.method_name() != "activityState") { result->NotImplemented(); return; }
    const auto* arguments = std::get_if<flutter::EncodableMap>(call.arguments());
    if (!arguments) { result->Error("INVALID_PID", "A foreground process is required."); return; }
    const auto it = arguments->find(flutter::EncodableValue("pid"));
    DWORD pid = 0;
    if (it != arguments->end()) {
      if (const auto* pid32 = std::get_if<int32_t>(&it->second)) pid = static_cast<DWORD>(*pid32);
      if (const auto* pid64 = std::get_if<int64_t>(&it->second)) pid = static_cast<DWORD>(*pid64);
    }
    // A Store app's sound comes from the app inside the frame host.
    const auto media_it = arguments->find(flutter::EncodableValue("mediaPid"));
    DWORD media_pid = pid;
    if (media_it != arguments->end()) {
      if (const auto* pid32 = std::get_if<int32_t>(&media_it->second)) media_pid = static_cast<DWORD>(*pid32);
      if (const auto* pid64 = std::get_if<int64_t>(&media_it->second)) media_pid = static_cast<DWORD>(*pid64);
    }
    if (media_pid == 0) media_pid = pid;
    DWORD foreground = 0;
    const HWND foreground_window = GetForegroundWindow();
    GetWindowThreadProcessId(foreground_window, &foreground);
    const auto browser = arguments->find(flutter::EncodableValue("browser"));
    const bool read_host = browser != arguments->end() &&
        std::get_if<bool>(&browser->second) && std::get<bool>(browser->second);
    LASTINPUTINFO input{sizeof(LASTINPUTINFO), 0};
    const bool idle_known = GetLastInputInfo(&input) != FALSE;
    const DWORD elapsed = static_cast<DWORD>(GetTickCount64()) - input.dwTime;
    // Input stamped just ahead of the tick count is no idle time, not 49 days.
    const DWORD idle = static_cast<int32_t>(elapsed) < 0 ? 0 : elapsed;
    MediaManager manager{nullptr};
    { const std::lock_guard<std::mutex> guard(state->mutex); manager = state->manager; }
    bool available = manager != nullptr;
    bool playing = false;
    // Audio and media playback only matter after 3 minutes without input; skip
    // cross-process COM/WinRT queries on the UI thread while the user is active.
    constexpr DWORD kIdleThresholdMs = 3 * 60 * 1000;
    if (idle_known && idle >= kIdleThresholdMs && pid != 0 && pid == foreground) {
      playing = HasActiveAudio(media_pid);
      if (manager && !playing) {
        try { playing = IsPlaying(manager, media_pid); }
        catch (const winrt::hresult_error&) { available = false; }
      }
    }
    flutter::EncodableMap payload{
        {flutter::EncodableValue("current"), flutter::EncodableValue(pid != 0 && pid == foreground)},
        {flutter::EncodableValue("idleMs"), flutter::EncodableValue(static_cast<int64_t>(idle))},
        {flutter::EncodableValue("idleKnown"), flutter::EncodableValue(idle_known)},
        {flutter::EncodableValue("mediaAvailable"), flutter::EncodableValue(available)},
        {flutter::EncodableValue("mediaPlaying"), flutter::EncodableValue(playing)},
    };
    if (!read_host && pid != 0) {
      const std::lock_guard<std::mutex> guard(state->mutex);
      // The extension reports from this browser, so the site read from its
      // address bar before is out of date.
      if (pid == state->bar_pid) {
        state->bar_forget = true;
        state->cached_window = nullptr;
      }
    }
    if (read_host && pid != 0 && pid == foreground) {
      BarReading fallback;
      bool dispatch = false;
      {
        const std::lock_guard<std::mutex> guard(state->mutex);
        if (!state->bar_started) {
          state->bar_started = true;
          std::thread(RunAddressBarWorker, state).detach();
        }
        if (state->bar_busy || state->bar_request_id != 0) {
          if (state->cached_window == foreground_window) fallback = state->cached_reading;
        } else {
          const uint64_t request_id = state->next_id++;
          state->bar_request_id = request_id;
          state->bar_request_window = foreground_window;
          state->bar_host_window = window_;
          state->bar_pid = pid;
          state->pending_activity.emplace(
              request_id, PendingActivity{std::move(result), std::move(payload), foreground_window, pid});
          dispatch = true;
        }
      }
      if (dispatch) {
        state->bar_cv.notify_one();
        return;
      }
      AddReading(payload, fallback);
    }
    result->Success(flutter::EncodableValue(std::move(payload)));
  });
}

bool ActivityProbe::SetForegroundWatch(bool enabled) {
  if (!enabled) {
    if (foreground_hook_) UnhookWinEvent(foreground_hook_);
    foreground_hook_ = nullptr;
    foreground_notification_window = nullptr;
    return true;
  }
  if (foreground_hook_) return true;
  foreground_notification_window = window_;
  foreground_hook_ = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND,
      nullptr, ForegroundChanged, 0, 0, WINEVENT_OUTOFCONTEXT);
  if (!foreground_hook_) foreground_notification_window = nullptr;
  return foreground_hook_ != nullptr;
}

// Ctrl+Alt+Shift+S, system-wide. Fails when another app already holds it.
bool ActivityProbe::SetStudyHotkey(bool enabled) {
  if (!enabled) {
    if (study_hotkey_) UnregisterHotKey(window_, kStudyHotkeyId);
    study_hotkey_ = false;
    return false;
  }
  if (!study_hotkey_) {
    study_hotkey_ = RegisterHotKey(window_, kStudyHotkeyId, MOD_CONTROL | MOD_ALT | MOD_SHIFT | MOD_NOREPEAT, 'S') != 0;
  }
  return study_hotkey_;
}

std::optional<LRESULT> ActivityProbe::HandleMessage(UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == WM_HOTKEY && wparam == static_cast<WPARAM>(kStudyHotkeyId)) {
    if (study_hotkey_) channel_->InvokeMethod("studyHotkey", nullptr);
    return 0;
  }
  if (message == kCatalogReady) {
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> response;
    std::optional<flutter::EncodableList> apps;
    {
      const std::lock_guard<std::mutex> guard(state_->mutex);
      response = std::move(state_->catalog_result);
      apps = std::move(state_->catalog_apps);
    }
    if (response) {
      if (apps) response->Success(flutter::EncodableValue(*apps));
      else response->Error("APP_SCAN_FAILED", "Could not read Windows applications. Try again or browse for an executable.");
    }
    return 0;
  }
  if (message == kDetailsReady) {
    std::vector<std::pair<std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>, flutter::EncodableMap>> ready;
    {
      const std::lock_guard<std::mutex> guard(state_->mutex);
      for (auto& [id, details] : state_->details) {
        if (const auto it = state_->pending_details.find(id); it != state_->pending_details.end()) {
          ready.emplace_back(std::move(it->second), std::move(details));
          state_->pending_details.erase(it);
        }
      }
      state_->details.clear();
    }
    for (auto& [response, details] : ready) response->Success(flutter::EncodableValue(std::move(details)));
    return 0;
  }
  if (message == kActivityReady) {
    std::vector<PendingActivity> ready;
    {
      const std::lock_guard<std::mutex> guard(state_->mutex);
      for (const auto& [id, reading] : state_->ready_readings) {
        if (const auto it = state_->pending_activity.find(id); it != state_->pending_activity.end()) {
          AddReading(it->second.payload, reading);
          ready.push_back(std::move(it->second));
          state_->pending_activity.erase(it);
        }
      }
      state_->ready_readings.clear();
    }
    DWORD current_pid = 0;
    const HWND current_window = GetForegroundWindow();
    GetWindowThreadProcessId(current_window, &current_pid);
    for (auto& item : ready) {
      if (current_window != item.target_window || current_pid != item.pid) {
        item.payload[flutter::EncodableValue("current")] = flutter::EncodableValue(false);
        AddReading(item.payload, {});
      }
      item.result->Success(flutter::EncodableValue(std::move(item.payload)));
    }
    return 0;
  }
  if (message == kForegroundChanged) {
    {
      const std::lock_guard<std::mutex> guard(state_->mutex);
      state_->cached_window = nullptr;
    }
    if (foreground_hook_) channel_->InvokeMethod("foregroundChanged", nullptr);
    return 0;
  }
  return restriction_.HandleMessage(message, wparam, lparam);
}

ActivityProbe::~ActivityProbe() {
  {
    const std::lock_guard<std::mutex> guard(state_->mutex);
    state_->alive = false;
    state_->manager = nullptr;
    state_->catalog_result.reset();
    state_->pending_details.clear();
    state_->details.clear();
    state_->pending_activity.clear();
    state_->ready_readings.clear();
  }
  state_->bar_cv.notify_all();
  SetForegroundWatch(false);
  SetStudyHotkey(false);
  channel_->SetMethodCallHandler(nullptr);
}
