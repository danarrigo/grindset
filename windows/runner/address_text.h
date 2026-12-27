#ifndef RUNNER_ADDRESS_TEXT_H_
#define RUNNER_ADDRESS_TEXT_H_

#include <algorithm>
#include <cwctype>
#include <optional>
#include <string>

// Standard C++ only: test/native/address_text_test.cpp runs without Windows.

inline std::wstring Lower(std::wstring text) {
  std::transform(text.begin(), text.end(), text.begin(), [](wchar_t c) {
    return static_cast<wchar_t>(std::towlower(c));
  });
  return text;
}

// The site a browser's address bar shows. Empty when the address is no
// website, as on a new tab, chrome://settings, C:/notes.pdf or localhost:3000.
// Unset when it can't tell, as for words typed there and left behind.
inline std::optional<std::wstring> HostOf(std::wstring text) {
  if (text.empty()) return L"";
  const auto end = text.find_first_of(L"/?#");
  const auto colon = text.find(L':');
  if (colon != std::wstring::npos && colon > 0 && (end == std::wstring::npos || colon < end)) {
    const auto name = Lower(text.substr(0, colon));
    if (text.compare(colon, 3, L"://") == 0) {
      if (name != L"http" && name != L"https") return L"";
      text = text.substr(colon + 3);
    } else {
      // "about:blank" or "C:/notes.pdf", unlike the port in "example.com:80".
      const bool scheme = std::all_of(name.begin(), name.end(), [](wchar_t c) {
        return std::iswalnum(c) || c == L'-' || c == L'+';
      });
      const bool port = colon + 1 < text.size() && std::iswdigit(text[colon + 1]);
      if (scheme && !port) return L"";
    }
  }
  text = text.substr(0, text.find_first_of(L"/?#"));
  if (const auto at = text.rfind(L'@'); at != std::wstring::npos) text = text.substr(at + 1);
  const auto port = text.find(L':');
  text = Lower(text.substr(0, port));
  if (text.empty() || text.size() > 253) return std::nullopt;
  for (const auto c : text) {
    if (!(std::iswalnum(c) || c == L'.' || c == L'-')) return std::nullopt;
  }
  if (text.find(L'.') != std::wstring::npos) return text;
  if (text == L"localhost" || port != std::wstring::npos) return L"";
  return std::nullopt;
}

#endif  // RUNNER_ADDRESS_TEXT_H_
