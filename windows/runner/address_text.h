#ifndef RUNNER_ADDRESS_TEXT_H_
#define RUNNER_ADDRESS_TEXT_H_

#include <algorithm>
#include <cwctype>
#include <optional>
#include <string>
#include <utility>
#include <vector>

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
  const auto space = [](wchar_t c) { return std::iswspace(c) != 0 || c == 0xA0; };
  text.erase(text.begin(), std::find_if_not(text.begin(), text.end(), space));
  text.erase(std::find_if_not(text.rbegin(), text.rend(), space).base(), text.end());
  // Only typing leaves spaces alone in a bar.
  if (text.empty()) return std::nullopt;
  const auto end = text.find_first_of(L"/?#");
  const auto colon = text.find(L':');
  if (colon != std::wstring::npos && colon > 0 && (end == std::wstring::npos || colon < end)) {
    const auto name = Lower(text.substr(0, colon));
    const bool scheme = std::all_of(name.begin(), name.end(), [](wchar_t c) {
      return std::iswalnum(c) || c == L'-' || c == L'+';
    });
    if (text.compare(colon, 3, L"://") == 0) {
      if (!scheme) return std::nullopt;
      if (name != L"http" && name != L"https") return L"";
      text = text.substr(colon + 3);
    } else {
      // "about:blank" or "C:/notes.pdf", unlike the port in "example.com:80".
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

inline bool SameSite(const std::wstring& a, const std::wstring& b) {
  const auto bare = [](const std::wstring& host) { return host.rfind(L"www.", 0) == 0 ? host.substr(4) : host; };
  return bare(a) == bare(b);
}

// Whether [page] on [host] is the new tab of a search engine, as Chromium's
// list of them has it.
inline bool IsSearchNewTab(const std::wstring& page, const std::wstring& host) {
  const auto scheme = page.find(L"://");
  const auto start = page.find(L'/', scheme == std::wstring::npos ? 0 : scheme + 3);
  if (start == std::wstring::npos) return false;
  const auto path = page.substr(start, page.find_first_of(L"?#", start) - start);
  const auto on = [&](const wchar_t* name) {
    const std::wstring site = name;
    return host.rfind(site, 0) == 0 || host.rfind(L"www." + site, 0) == 0;
  };
  return (path == L"/_/chrome/newtab" && on(L"google.")) ||
         (path == L"/chrome/newtab" && (on(L"bing.") || on(L"yandex."))) ||
         (path == L"/chrome_newtab" && on(L"duckduckgo.")) ||
         ((path == L"/newtab" || path == L"/newtab/") && on(L"ecosia."));
}

// A page on screen: the address it gives itself, its size, and whether the
// browser shows it in a panel beside the tab.
struct PageView {
  std::wstring address;
  long long area = 0;
  bool panel = false;
};

// Whether [address] is the developer tools, docked beside the page they inspect.
inline bool IsDevTools(const std::wstring& address) {
  return address.rfind(L"devtools://", 0) == 0 || address.rfind(L"chrome://devtools/", 0) == 0 ||
         address.rfind(L"about:devtools", 0) == 0;
}

// The address of the page that Firefox's reader view shows, or [page] itself.
inline std::wstring ReadPage(const std::wstring& page) {
  const std::wstring reader = L"about:reader?url=";
  if (page.rfind(reader, 0) != 0) return page;
  auto address = page.substr(reader.size());
  for (const auto& [code, text] : {std::pair{L"%3A", L":"}, std::pair{L"%2F", L"/"}}) {
    for (auto at = address.find(code); at != std::wstring::npos; at = address.find(code)) address.replace(at, 3, text);
  }
  return address;
}

// The addresses of [views] without the pages beside the tab, such as an AI
// chat: the bar is never about them, so text that names one must not hide the
// tab. A page a quarter as large as the largest one counts as beside it.
inline std::vector<std::wstring> TabPages(const std::vector<PageView>& views) {
  long long largest = 0;
  for (const auto& view : views) {
    if (!view.panel && !IsDevTools(view.address)) largest = std::max(largest, view.area);
  }
  std::vector<std::wstring> tab;
  std::vector<std::wstring> all;
  for (const auto& view : views) {
    all.push_back(view.address);
    const bool beside = view.area > 0 && view.area * 4 <= largest;
    if (!view.panel && !beside) tab.push_back(view.address);
  }
  return tab.empty() ? all : tab;
}

// The sites of [pages], empty for one that is no website.
inline std::vector<std::wstring> PageHosts(const std::vector<std::wstring>& pages) {
  std::vector<std::wstring> hosts;
  for (const auto& page : pages) {
    // Chrome's list of suggestions is a page of its own.
    if (page.rfind(L"chrome://omnibox-popup", 0) == 0) continue;
    auto host = HostOf(ReadPage(page)).value_or(L"");
    // Edge's new tab is a website of its own.
    if (host == L"ntp.msn.com" || IsSearchNewTab(page, host)) host.clear();
    hosts.push_back(std::move(host));
  }
  return hosts;
}

// The site in front when the bar shows [shown] and showed [before] until now,
// going by the [pages]' own addresses. Without any, what the bar shows. No
// text in the bar hides a website among them.
inline std::optional<std::wstring> SiteOnPage(const std::optional<std::wstring>& shown,
                                              const std::optional<std::wstring>& before,
                                              const std::vector<std::wstring>& pages) {
  const auto hosts = PageHosts(pages);
  if (hosts.empty()) return shown;
  for (const auto& site : {shown, before}) {
    if (!site || site->empty()) continue;
    for (const auto& host : hosts) {
      if (SameSite(host, *site)) return site;
    }
  }
  for (const auto& host : hosts) {
    if (!host.empty()) return host;
  }
  return L"";
}

// How long after the last change to its text a bar with the keyboard focus
// counts as being typed in. As typingGrace in lib/app_controller.dart.
constexpr unsigned long long kTypingGraceMs = 5000;

// What a bar with the keyboard focus says about the site in front.
struct FocusedBar {
  std::optional<std::wstring> site;
  // Another address is being typed, or was just cleared, over [site].
  bool typing = false;
};

// Reads a bar with the keyboard focus that holds [text], over the site read
// [before]. While it is being typed in, that site stays. Once its text is left
// alone, [typed] no more, the [pages] on screen decide alone, so a cleared or
// half-typed bar hides no site.
inline FocusedBar ReadFocusedBar(const std::wstring& text, const std::optional<std::wstring>& before,
                                 const std::vector<std::wstring>& pages, bool typed) {
  const auto shown = HostOf(text);
  if (!typed) {
    if (PageHosts(pages).empty()) return {text.empty() ? std::optional<std::wstring>(L"") : before, false};
    const bool site_shown = shown && !shown->empty();
    return {SiteOnPage(site_shown ? shown : std::nullopt, before, pages), false};
  }
  if (text.empty()) {
    // A new tab, unless the site from before is still there.
    const auto site = SiteOnPage(shown, before ? before : std::optional<std::wstring>(L""), pages);
    return {site, site && !site->empty()};
  }
  return {before, before && !before->empty() && !(shown && SameSite(*shown, *before))};
}

#endif  // RUNNER_ADDRESS_TEXT_H_
