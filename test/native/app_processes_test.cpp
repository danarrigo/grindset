// Which processes count as the app in front when it plays sound.
// Run: g++ -std=c++17 -Iwindows/runner test/native/app_processes_test.cpp -o app_processes_test && ./app_processes_test

#include "app_processes.h"

#include <cstdio>
#include <set>
#include <string>
#include <vector>

int main() {
  const std::wstring chrome = L"C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe";
  const std::wstring other = L"C:\\Program Files\\Player\\player.exe";
  const struct {
    const char* what;
    std::vector<ProcessInfo> processes;
    std::set<uint32_t> app;
  } cases[] = {
      {"the audio service", {{10, 1, chrome, 100}, {11, 10, chrome, 200}}, {10, 11}},
      {"a grandchild, listed first", {{12, 11, chrome, 300}, {11, 10, chrome, 200}, {10, 1, chrome, 100}}, {10, 11, 12}},
      {"paths in another case", {{10, 1, chrome, 100}, {11, 10, L"c:\\program files\\google\\chrome\\application\\CHROME.EXE", 200}}, {10, 11}},
      {"another app it started", {{10, 1, chrome, 100}, {20, 10, other, 200}}, {10}},
      {"the same name elsewhere", {{10, 1, chrome, 100}, {11, 10, L"C:\\Temp\\chrome.exe", 200}}, {10}},
      {"through a helper of another name", {{10, 1, chrome, 100}, {20, 10, other, 200}, {11, 20, chrome, 300}}, {10, 11}},
      {"a separate instance", {{10, 1, chrome, 100}, {30, 1, chrome, 200}}, {10}},
      {"the main process's own parent", {{1, 0, chrome, 50}, {10, 1, chrome, 100}}, {10}},
      {"a reused parent id", {{10, 1, chrome, 500}, {11, 10, chrome, 200}}, {10}},
      {"a reused id on the way up", {{10, 1, chrome, 100}, {20, 10, other, 900}, {11, 20, chrome, 300}}, {10}},
      {"an unknown start", {{10, 1, chrome, 100}, {11, 10, chrome, 0}}, {10}},
      {"an unknown executable", {{10, 1, L"", 100}, {11, 10, L"", 200}}, {10}},
      {"a parent that has ended", {{10, 1, chrome, 100}, {12, 11, chrome, 300}}, {10}},
      {"a loop of reused ids", {{10, 1, chrome, 100}, {11, 12, chrome, 200}, {12, 11, chrome, 200}}, {10}},
      {"no main process", {{11, 10, chrome, 200}}, {10}},
  };
  int failed = 0;
  for (const auto& test : cases) {
    if (AppProcesses(test.processes, 10) == test.app) continue;
    ++failed;
    std::printf("%s: wrong processes\n", test.what);
  }
  std::printf("%zu cases, %d failed\n", sizeof(cases) / sizeof(cases[0]), failed);
  return failed == 0 ? 0 : 1;
}
