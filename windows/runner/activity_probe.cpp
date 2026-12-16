#include "activity_probe.h"
#include "windows_apps.h"

#include <windows.h>
#include <appmodel.h>
#include <audiopolicy.h>
#include <mmdeviceapi.h>
#include <uiautomation.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Media.Control.h>
#include <flutter/standard_method_codec.h>
#include <algorithm>
#include <condition_variable>
#include <cstdint>
#include <cwctype>
#include <iterator>
#include <mutex>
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
  std::string cached_host;
  HWND cached_window = nullptr;
  std::unordered_map<uint64_t, PendingActivity> pending_activity;
  std::vector<std::pair<uint64_t, std::string>> ready_hosts;
};

namespace {
std::wstring Lower(std::wstring text) {
  std::transform(text.begin(), text.end(), text.begin(), [](wchar_t c) {
    return static_cast<wchar_t>(std::towlower(c));
  });
  return text;
}

bool HasActiveAudio(DWORD pid) {
  winrt::com_ptr<IMMDeviceEnumerator> devices;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                              __uuidof(IMMDeviceEnumerator), devices.put_void()))) return false;
  winrt::com_ptr<IMMDeviceCollection> endpoints;
  if (FAILED(devices->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, endpoints.put()))) return false;
  UINT count = 0;
  endpoints->GetCount(&count);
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
      if (detail->GetProcessId(&owner) == S_OK && owner == pid &&
          SUCCEEDED(session->GetState(&status)) && status == AudioSessionStateActive) return true;
    }
  }
  return false;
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
      if (session.GetPlaybackInfo().PlaybackStatus() == PlaybackStatus::Playing) return true;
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
  winrt::com_ptr<IUIAutomationElement> bar;
  ULONGLONG searched_at = 0;
  std::wstring host;
};

std::wstring HostOf(std::wstring text) {
  if (text.empty() || text.find_first_of(L" \t") != std::wstring::npos) return L"";
  const auto scheme = text.find(L"://");
  if (scheme != std::wstring::npos) {
    const auto name = Lower(text.substr(0, scheme));
    if (name != L"http" && name != L"https") return L"";
    text = text.substr(scheme + 3);
  }
  text = text.substr(0, text.find_first_of(L"/?#"));
  if (const auto at = text.rfind(L'@'); at != std::wstring::npos) text = text.substr(at + 1);
  text = Lower(text.substr(0, text.find(L':')));
  if (text.size() > 253 || text.find(L'.') == std::wstring::npos) return L"";
  for (const auto c : text) {
    if (!(std::iswalnum(c) || c == L'.' || c == L'-')) return L"";
  }
  return text;
}

std::wstring BrowserHost(AddressBar& state, HWND window) {
  if (!state.automation &&
      FAILED(CoCreateInstance(__uuidof(CUIAutomation), nullptr, CLSCTX_INPROC_SERVER,
                              __uuidof(IUIAutomation), state.automation.put_void()))) return L"";
  const auto now = GetTickCount64();
  if (window != state.window) {
    state = AddressBar{state.automation, window};
  }
  if (!state.bar && now - state.searched_at >= 5000) {
    state.searched_at = now;
    winrt::com_ptr<IUIAutomationElement> root;
    winrt::com_ptr<IUIAutomationCondition> chromium, gecko, either;
    VARIANT chromium_class{};
    chromium_class.vt = VT_BSTR;
    chromium_class.bstrVal = SysAllocString(L"OmniboxViewViews");
    VARIANT gecko_id{};
    gecko_id.vt = VT_BSTR;
    gecko_id.bstrVal = SysAllocString(L"urlbar-input");
    if (SUCCEEDED(state.automation->ElementFromHandle(window, root.put())) &&
        SUCCEEDED(state.automation->CreatePropertyCondition(UIA_ClassNamePropertyId, chromium_class, chromium.put())) &&
        SUCCEEDED(state.automation->CreatePropertyCondition(UIA_AutomationIdPropertyId, gecko_id, gecko.put())) &&
        SUCCEEDED(state.automation->CreateOrCondition(chromium.get(), gecko.get(), either.put()))) {
      root->FindFirst(TreeScope_Descendants, either.get(), state.bar.put());
    }
    VariantClear(&chromium_class);
    VariantClear(&gecko_id);
  }
  if (!state.bar) return L"";
  // While someone types in the bar it holds their text, not the page's site.
  VARIANT focused{};
  if (SUCCEEDED(state.bar->GetCurrentPropertyValue(UIA_HasKeyboardFocusPropertyId, &focused))) {
    const bool has_focus = focused.vt == VT_BOOL && focused.boolVal == VARIANT_TRUE;
    VariantClear(&focused);
    if (has_focus) return state.host;
  }
  VARIANT value{};
  if (FAILED(state.bar->GetCurrentPropertyValue(UIA_ValueValuePropertyId, &value))) {
    state.bar = nullptr;
    return L"";
  }
  state.host = value.vt == VT_BSTR && value.bstrVal ? HostOf(value.bstrVal) : L"";
  VariantClear(&value);
  return state.host;
}

std::string Utf8(const std::wstring& text) {
  if (text.empty()) return "";
  const int size = WideCharToMultiByte(CP_UTF8, 0, text.c_str(), static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
  std::string result(size, '\0');
  WideCharToMultiByte(CP_UTF8, 0, text.c_str(), static_cast<int>(text.size()), result.data(), size, nullptr, nullptr);
  return result;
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
      }
      std::string resolved;
      try {
        if (SUCCEEDED(com) || com == RPC_E_CHANGED_MODE) {
          resolved = Utf8(BrowserHost(address_bar, target));
        }
      } catch (...) {
        resolved.clear();
      }
      {
        const std::lock_guard<std::mutex> guard(state->mutex);
        state->bar_busy = false;
        if (!state->alive) break;
        state->cached_window = target;
        state->cached_host = resolved;
        state->ready_hosts.emplace_back(request_id, std::move(resolved));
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
        state->manager = manager;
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
      // Closes the current tab of a browser on a blocked site, only while that
      // browser is still the window in front.
      DWORD pid = 0;
      if (args) {
        const auto it = args->find(flutter::EncodableValue("pid"));
        if (it != args->end()) {
          if (const auto* pid32 = std::get_if<int32_t>(&it->second)) pid = static_cast<DWORD>(*pid32);
          if (const auto* pid64 = std::get_if<int64_t>(&it->second)) pid = static_cast<DWORD>(*pid64);
        }
      }
      DWORD foreground = 0;
      GetWindowThreadProcessId(GetForegroundWindow(), &foreground);
      if (pid == 0 || pid != foreground) { result->Success(flutter::EncodableValue(false)); return; }
      std::vector<INPUT> keys;
      auto push = [&](WORD vk, DWORD flags = 0) {
        INPUT in{};
        in.type = INPUT_KEYBOARD;
        in.ki.wVk = vk;
        in.ki.dwFlags = flags;
        keys.push_back(in);
      };
      // Release held Shift/Alt so Ctrl+W does not become Ctrl+Shift+W (close window).
      constexpr WORD mods[] = {VK_LSHIFT, VK_RSHIFT, VK_LMENU, VK_RMENU};
      for (const WORD mod : mods) {
        if (GetAsyncKeyState(mod) & 0x8000) push(mod, KEYEVENTF_KEYUP);
      }
      push(VK_CONTROL);
      push('W');
      push('W', KEYEVENTF_KEYUP);
      push(VK_CONTROL, KEYEVENTF_KEYUP);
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
    DWORD foreground = 0;
    const HWND foreground_window = GetForegroundWindow();
    GetWindowThreadProcessId(foreground_window, &foreground);
    const auto browser = arguments->find(flutter::EncodableValue("browser"));
    const bool read_host = browser != arguments->end() &&
        std::get_if<bool>(&browser->second) && std::get<bool>(browser->second);
    LASTINPUTINFO input{sizeof(LASTINPUTINFO), 0};
    const bool idle_known = GetLastInputInfo(&input) != FALSE;
    const DWORD idle = static_cast<DWORD>(GetTickCount64()) - input.dwTime;
    MediaManager manager{nullptr};
    { const std::lock_guard<std::mutex> guard(state->mutex); manager = state->manager; }
    bool available = manager != nullptr;
    bool playing = HasActiveAudio(pid);
    if (manager && !playing) {
      try { playing = IsPlaying(manager, pid); }
      catch (const winrt::hresult_error&) { available = false; }
    }
    flutter::EncodableMap payload{
        {flutter::EncodableValue("current"), flutter::EncodableValue(pid != 0 && pid == foreground)},
        {flutter::EncodableValue("idleMs"), flutter::EncodableValue(static_cast<int64_t>(idle))},
        {flutter::EncodableValue("idleKnown"), flutter::EncodableValue(idle_known)},
        {flutter::EncodableValue("mediaAvailable"), flutter::EncodableValue(available)},
        {flutter::EncodableValue("mediaPlaying"), flutter::EncodableValue(playing)},
        {flutter::EncodableValue("host"), flutter::EncodableValue(std::string())},
    };
    if (read_host && pid != 0 && pid == foreground) {
      std::string fallback_host;
      bool dispatch = false;
      {
        const std::lock_guard<std::mutex> guard(state->mutex);
        if (!state->bar_started) {
          state->bar_started = true;
          std::thread(RunAddressBarWorker, state).detach();
        }
        if (state->bar_busy || state->bar_request_id != 0) {
          if (state->cached_window == foreground_window) fallback_host = state->cached_host;
        } else {
          const uint64_t request_id = state->next_id++;
          state->bar_request_id = request_id;
          state->bar_request_window = foreground_window;
          state->bar_host_window = window_;
          state->pending_activity.emplace(
              request_id, PendingActivity{std::move(result), std::move(payload), foreground_window, pid});
          dispatch = true;
        }
      }
      if (dispatch) {
        state->bar_cv.notify_one();
        return;
      }
      payload[flutter::EncodableValue("host")] = flutter::EncodableValue(std::move(fallback_host));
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
      for (auto& [id, host] : state_->ready_hosts) {
        if (const auto it = state_->pending_activity.find(id); it != state_->pending_activity.end()) {
          it->second.payload[flutter::EncodableValue("host")] = flutter::EncodableValue(std::move(host));
          ready.push_back(std::move(it->second));
          state_->pending_activity.erase(it);
        }
      }
      state_->ready_hosts.clear();
    }
    DWORD current_pid = 0;
    const HWND current_window = GetForegroundWindow();
    GetWindowThreadProcessId(current_window, &current_pid);
    for (auto& item : ready) {
      if (current_window != item.target_window || current_pid != item.pid) {
        item.payload[flutter::EncodableValue("current")] = flutter::EncodableValue(false);
        item.payload[flutter::EncodableValue("host")] = flutter::EncodableValue(std::string());
      }
      item.result->Success(flutter::EncodableValue(std::move(item.payload)));
    }
    return 0;
  }
  if (message == kForegroundChanged) {
    if (foreground_hook_) channel_->InvokeMethod("foregroundChanged", nullptr);
    return 0;
  }
  return restriction_.HandleMessage(message, wparam, lparam);
}

ActivityProbe::~ActivityProbe() {
  {
    const std::lock_guard<std::mutex> guard(state_->mutex);
    state_->alive = false;
    state_->catalog_result.reset();
    state_->pending_details.clear();
    state_->details.clear();
    state_->pending_activity.clear();
    state_->ready_hosts.clear();
  }
  state_->bar_cv.notify_all();
  SetForegroundWatch(false);
  SetStudyHotkey(false);
  channel_->SetMethodCallHandler(nullptr);
}
