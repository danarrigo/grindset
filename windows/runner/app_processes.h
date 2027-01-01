#ifndef RUNNER_APP_PROCESSES_H_
#define RUNNER_APP_PROCESSES_H_

#include <cstdint>
#include <cwctype>
#include <set>
#include <string>
#include <vector>

// Standard C++ only: test/native/app_processes_test.cpp runs without Windows.

struct ProcessInfo {
  uint32_t pid = 0;
  uint32_t parent = 0;
  // Full path; empty when it can't be read.
  std::wstring executable;
  // Creation time; 0 when it can't be read.
  uint64_t started = 0;
};

// The processes of the app whose main process is [main]: it, and those that
// descend from it and run the same executable.
inline std::set<uint32_t> AppProcesses(const std::vector<ProcessInfo>& processes, uint32_t main) {
  const auto find = [&](uint32_t pid) -> const ProcessInfo* {
    for (const auto& process : processes) {
      if (process.pid == pid) return &process;
    }
    return nullptr;
  };
  const auto same = [](const std::wstring& a, const std::wstring& b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); ++i) {
      if (std::towlower(a[i]) != std::towlower(b[i])) return false;
    }
    return true;
  };
  std::set<uint32_t> app{main};
  const auto* root = find(main);
  if (!root || root->executable.empty()) return app;
  for (const auto& process : processes) {
    if (!same(process.executable, root->executable)) continue;
    const auto* child = &process;
    // The bound ends a loop of reused process ids.
    for (size_t step = 0; step < processes.size(); ++step) {
      const auto* parent = find(child->parent);
      // A parent younger than its child only reuses the real parent's id.
      if (!parent || parent->started == 0 || child->started == 0 || parent->started > child->started) break;
      if (parent->pid == main) {
        app.insert(process.pid);
        break;
      }
      child = parent;
    }
  }
  return app;
}

#endif  // RUNNER_APP_PROCESSES_H_
