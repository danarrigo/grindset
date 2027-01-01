// What an address bar's text says about the site in front.
// Run: g++ -std=c++17 -Iwindows/runner test/native/address_text_test.cpp -o address_text_test && ./address_text_test

#include "address_text.h"

#include <cstdio>
#include <optional>
#include <string>
#include <vector>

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
      // Typed with spaces around it, or as no address at all.
      {L" https://a", unknown},
      {L"  https://youtube.com/x ", L"youtube.com"},
      {L"\t\u00a0about:blank", none},
      {L"   ", unknown},
      {L"not a scheme://a", unknown},
  };
  int failed = 0;
  for (const auto& [text, site] : cases) {
    const auto got = HostOf(text);
    if (got == site) continue;
    ++failed;
    std::printf("%ls: got %ls\n", text, !got ? L"unknown" : got->empty() ? L"no site" : got->c_str());
  }
  std::printf("%zu addresses, %d failed\n", sizeof(cases) / sizeof(cases[0]), failed);

  const std::optional<std::wstring> youtube = L"youtube.com";
  const std::optional<std::wstring> example = L"example.com";
  const std::wstring on_example = L"https://example.com/a?b=youtube.com";
  const std::wstring edge_tab = L"https://ntp.msn.com/edge/ntp?locale=en&title=New%20tab";
  const struct {
    const char* what;
    std::optional<std::wstring> shown;
    std::optional<std::wstring> before;
    std::vector<std::wstring> pages;
    std::optional<std::wstring> site;
  } looks[] = {
      {"an address typed and left behind", youtube, example, {on_example}, example},
      {"the same after coming back to the browser", youtube, unknown, {on_example}, example},
      {"words typed and left behind", unknown, example, {on_example}, example},
      {"the bar cleared and left behind", none, example, {on_example}, example},
      {"an address typed on a new tab", youtube, none, {L"chrome://new-tab-page/"}, none},
      {"Edge's new tab, after another tab", none, example, {edge_tab}, none},
      {"Edge's new tab, after coming back to it", none, unknown, {edge_tab}, none},
      {"an address typed on Edge's new tab", youtube, none, {edge_tab}, none},
      {"the same after coming back to the browser", youtube, unknown, {edge_tab}, none},
      {"words typed on Edge's new tab", unknown, none, {edge_tab}, none},
      {"a site opened from Edge's new tab", youtube, none, {L"https://www.youtube.com/"}, youtube},
      {"a search engine's own new tab", none, example, {L"https://duckduckgo.com/chrome_newtab"}, none},
      {"Google's own new tab", none, example, {L"https://www.google.com/_/chrome/newtab?ie=UTF-8"}, none},
      {"Ecosia's own new tab", none, example, {L"https://www.ecosia.org/newtab/"}, none},
      {"a site that only names a page like one", none, example, {L"https://www.youtube.com/newtab"}, L"www.youtube.com"},
      {"a search on such an engine", none, example, {L"https://duckduckgo.com/?q=chrome_newtab"}, L"duckduckgo.com"},
      {"about:blank typed and left behind over another tab", none, example, {L"https://www.youtube.com/"}, L"www.youtube.com"},
      {"the same over the same tab", none, youtube, {L"https://www.youtube.com/"}, youtube},
      {"the same beside a page that is no website", none, example, {L"chrome://history/", L"https://www.youtube.com/"}, L"www.youtube.com"},
      {"no bar, as in full screen", unknown, unknown, {L"https://www.youtube.com/watch?v=1"}, L"www.youtube.com"},
      {"no bar, on a page that is no website", unknown, youtube, {L"chrome://settings/"}, none},
      {"no bar, and a page that says nothing", unknown, youtube, {}, unknown},
      {"Firefox's reader view of a site", youtube, youtube, {L"about:reader?url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3D1"}, youtube},
      {"the same, without a bar", unknown, none, {L"about:reader?url=https%3A%2F%2Fexample.com%2Fa"}, example},
      {"Firefox's reader view of a file", none, none, {L"about:reader?url=file%3A%2F%2F%2FC%3A%2Fa.html"}, none},
      {"MSN itself", L"msn.com", none, {L"https://www.msn.com/en-us"}, L"msn.com"},
      {"a site that opened", youtube, example, {L"https://www.youtube.com/watch?v=1"}, youtube},
      {"a site still loading", youtube, example, {on_example}, example},
      {"settings opened", none, example, {L"chrome://settings/"}, none},
      {"a cleared bar, after coming back to the browser", none, unknown, {on_example}, example},
      {"two pages side by side", youtube, example, {on_example, L"https://www.youtube.com/"}, youtube},
      {"Chrome's suggestions still open", youtube, example, {L"chrome://omnibox-popup.top-chrome/", on_example}, example},
      {"only Chrome's suggestions", youtube, example, {L"chrome://omnibox-popup.top-chrome/"}, youtube},
      {"a browser whose page says nothing", youtube, example, {}, youtube},
      {"words, and a page that says nothing", unknown, example, {}, unknown},
      {"a name the bar shows in other letters", L"bücher.example", unknown, {L"https://xn--bcher-kva.example/"}, L"xn--bcher-kva.example"},
  };
  int wrong = 0;
  for (const auto& look : looks) {
    const auto got = SiteOnPage(look.shown, look.before, look.pages);
    if (got == look.site) continue;
    ++wrong;
    std::printf("%s: got %ls\n", look.what, !got ? L"unknown" : got->empty() ? L"no site" : got->c_str());
  }
  std::printf("%zu looks at a page, %d failed\n", sizeof(looks) / sizeof(looks[0]), wrong);
  failed += wrong;

  const std::wstring on_youtube = L"https://www.youtube.com/watch?v=1";
  const std::wstring new_tab = L"chrome://new-tab-page/";
  const struct {
    const char* what;
    const wchar_t* text;
    std::optional<std::wstring> before;
    std::vector<std::wstring> pages;
    bool typed;
    std::optional<std::wstring> site;
    bool typing;
  } bars[] = {
      {"a bar just cleared over a site", L"", youtube, {on_youtube}, true, youtube, true},
      {"a bar left cleared over a site", L"", youtube, {on_youtube}, false, youtube, false},
      {"a letter just typed over a site", L"e", youtube, {}, true, youtube, true},
      {"a letter left over a site", L"e", youtube, {on_youtube}, false, youtube, false},
      {"another address just typed over a site", L"example.com", youtube, {}, true, youtube, true},
      {"another address left over a site", L"example.com", youtube, {on_youtube}, false, youtube, false},
      {"the bar only clicked", L"youtube.com/watch?v=1", youtube, {}, true, youtube, false},
      {"a new tab just opened", L"", youtube, {new_tab}, true, none, false},
      {"a new tab left alone", L"", none, {new_tab}, false, none, false},
      {"a letter left on a new tab", L"e", none, {new_tab}, false, none, false},
      {"Edge's new tab left alone", L"", youtube, {edge_tab}, false, none, false},
      {"cleared before the site was ever read", L"", unknown, {on_youtube}, true, L"www.youtube.com", true},
      {"about:blank left over a site", L"about:blank", youtube, {on_youtube}, false, youtube, false},
      {"the same, left alone", L"", unknown, {on_youtube}, false, L"www.youtube.com", false},
      {"cleared right after leaving a new tab, left alone", L"", none, {on_youtube}, false, L"www.youtube.com", false},
      {"another tab whose bar has the focus too", L"youtube.com", example, {on_youtube}, false, youtube, false},
      {"cleared, and the page says nothing", L"", youtube, {}, false, none, false},
      {"a letter left, and the page says nothing", L"e", youtube, {}, false, youtube, false},
      {"another address left, and the page says nothing", L"example.com", youtube, {}, false, youtube, false},
      {"cleared under Chrome's suggestions", L"", youtube, {L"chrome://omnibox-popup.top-chrome/", on_youtube}, false, youtube, false},
  };
  int misread = 0;
  for (const auto& bar : bars) {
    const auto got = ReadFocusedBar(bar.text, bar.before, bar.pages, bar.typed);
    if (got.site == bar.site && got.typing == bar.typing) continue;
    ++misread;
    std::printf("%s: got %ls%s\n", bar.what, !got.site ? L"unknown" : got.site->empty() ? L"no site" : got.site->c_str(),
                got.typing ? ", typing" : "");
  }
  std::printf("%zu focused bars, %d failed\n", sizeof(bars) / sizeof(bars[0]), misread);
  failed += misread;

  const std::wstring chat = L"https://chat.example/";
  const std::wstring devtools = L"devtools://devtools/bundled/devtools_app.html";
  const struct {
    const char* what;
    std::vector<PageView> views;
    std::vector<std::wstring> pages;
  } views[] = {
      {"one page", {{on_youtube, 100}}, {on_youtube}},
      {"a side panel, named first", {{chat, 90, true}, {on_youtube, 100}}, {on_youtube}},
      {"a sidebar no one names", {{on_youtube, 1000}, {chat, 250}}, {on_youtube}},
      {"a split view", {{on_example, 700}, {on_youtube, 300}}, {on_example, on_youtube}},
      {"a site beside large developer tools", {{on_youtube, 200}, {devtools, 1000}}, {on_youtube, devtools}},
      {"a site beside Firefox's large developer tools", {{on_youtube, 200}, {L"about:devtools-toolbox", 1000}}, {on_youtube, L"about:devtools-toolbox"}},
      {"pages without a size", {{on_example}, {on_youtube}}, {on_example, on_youtube}},
      {"only a side panel", {{chat, 100, true}}, {chat}},
      {"none", {}, {}},
  };
  int mixed = 0;
  for (const auto& view : views) {
    if (TabPages(view.views) == view.pages) continue;
    ++mixed;
    std::printf("%s: wrong pages\n", view.what);
  }
  // Text that names the page in the side panel does not hide the tab.
  if (SiteOnPage(L"chat.example", youtube, TabPages({{chat, 250, true}, {on_youtube, 1000}})) != youtube) {
    ++mixed;
    std::printf("a side panel hid the tab\n");
  }
  std::printf("%zu sets of pages, %d failed\n", sizeof(views) / sizeof(views[0]), mixed);
  failed += mixed;
  return failed == 0 ? 0 : 1;
}
