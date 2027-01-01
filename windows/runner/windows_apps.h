#ifndef RUNNER_WINDOWS_APPS_H_
#define RUNNER_WINDOWS_APPS_H_
#include <windows.h>
#include <flutter/encodable_value.h>
#include <string>
#include <vector>

bool IsProtectedWindowsApp(const std::wstring& executable);
// Whether Windows lets this process send input and window commands to
// [target_pid]: never to one that runs at a higher integrity level, such as as
// administrator.
bool CanSendInputToProcess(DWORD target_pid);
flutter::EncodableList ListWindowsApps();
flutter::EncodableValue DescribeWindowsApp(const std::string& path);
// Label and PNG icon for each running or registered executable name. Call off
// the UI thread; it initializes COM for the calling thread.
flutter::EncodableMap WindowsAppDetails(const std::vector<std::string>& executables);
#endif
