# Websites on Windows without the extension

When the Grindset extension is not reporting from the browser in front, Windows reads the site from the browser's address bar through UI Automation. The code is `activityState` with `browser: true` in `windows/runner/activity_probe.cpp`. A browser is one in the catalog's "Whole browser" category or in Windows' own list of installed browsers. The window's class tells its kind, and Grindset reads these elements:

- Browsers based on Chromium, such as Chrome, Edge, Brave and Opera: the element with class `OmniboxViewViews`.
- Browsers based on Firefox, such as Firefox and Zen: the element with id `urlbar-input`. Zen's little windows have no address bar, so Grindset can't read sites there.

Native code returns only the host and drops paths and queries. While the address bar has keyboard focus, someone may be typing, so Grindset keeps the last site and never returns the text:

- When the bar is empty, it is a new tab with no site open. Nothing is counted or closed. The same goes for an address that is no website, such as the browser's settings, a file on the PC or `localhost`. `windows/runner/address_text.h` decides this.
- When the bar holds anything else, such as words typed there and left behind, Grindset can't tell which site is open.
- When another address is being typed over a blocked site, its tab is not closed and it does not count until the keyboard focus leaves the bar.
- While the extension reports, Grindset forgets the last site.

So a blocked site stays open for someone who clears its address.

The site counts as web usage, like a report from the extension. When the site is blocked, Grindset closes that tab with Ctrl+W, sent only while the browser is still in front, and shows a notification. In strict mode, Grindset no longer blocks a whole browser when it can read the site.

A browser update that renames these elements breaks this until Grindset updates the names. The extension is still the better way. It shows a block page in the tab and knows when media is playing.
