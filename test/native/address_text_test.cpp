// What an address bar's text says about the site in front.
// Run: g++ -std=c++17 -Iwindows/runner test/native/address_text_test.cpp -o address_text_test && ./address_text_test

#include "address_text.h"

#include <cstdio>
#include <optional>
#include <string>

int main() {
  const std::optional<std::wstring> unknown;
  const std::optional<std::wstring> none = L"";
  const struct {
    const wchar_t* text;
    std::optional<std::wstring> site;
  } cases[] = {
      {L"youtube.com/watch?v=1", L"youtube.com"},
      {L"https://www.YouTube.com/", L"www.youtube.com"},
      {L"http://example.com:8080/a", L"example.com"},
      {L"example.com:8080", L"example.com"},
      {L"https://user:pw@example.com/x", L"example.com"},
      {L"example.com?next=http://other.com", L"example.com"},
      {L"192.168.1.1/admin", L"192.168.1.1"},
      // As Chrome 159 and Edge 159 show them.
      {L"", none},
      {L"chrome://settings", none},
      {L"edge://settings/profiles", none},
      {L"about:blank", none},
      {L"C:/Users/Me/My notes.pdf", none},
      {L"C:/", none},
      {L"localhost:3000", none},
      {L"view-source:www.example.com/b", none},
      // As Firefox shows them.
      {L"about:preferences#general", none},
      {L"file:///C:/notes.pdf", none},
      {L"moz-extension://ab-cd/page.html", none},
      {L"localhost", none},
      {L"http://localhost:3000/", none},
      {L"nas:5000/x", none},
      {L"abc", unknown},
      {L"cute cats", unknown},
      {L"what is this: a test", unknown},
      {L"exa_mple.com", unknown},
      {L"https://", unknown},
  };
  int failed = 0;
  for (const auto& [text, site] : cases) {
    const auto got = HostOf(text);
    if (got == site) continue;
    ++failed;
    std::printf("%ls: got %ls\n", text, !got ? L"unknown" : got->empty() ? L"no site" : got->c_str());
  }
  std::printf("%zu addresses, %d failed\n", sizeof(cases) / sizeof(cases[0]), failed);
  return failed == 0 ? 0 : 1;
}
