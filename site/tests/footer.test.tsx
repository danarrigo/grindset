import { cleanup, render } from "@testing-library/react";
import { afterEach, expect, test, vi } from "vitest";

vi.mock("next/link", () => ({
  default: ({ href, children, ...props }: { href: string; children: React.ReactNode }) => (
    <a href={href} data-client-navigation="" {...props}>
      {children}
    </a>
  ),
}));

import { SiteFooter } from "@/components/chrome";

afterEach(cleanup);

test("account pages open with a full page load, so they get their strict policy", () => {
  const { getByText } = render(<SiteFooter />);
  for (const [label, href] of [
    ["Reset password", "/reset-password/"],
    ["Delete your account", "/delete-account/"],
  ]) {
    const link = getByText(label).closest("a");
    expect(link?.getAttribute("href")).toBe(href);
    expect(link?.hasAttribute("data-client-navigation")).toBe(false);
  }
  expect(getByText("Privacy policy").closest("a")?.hasAttribute("data-client-navigation")).toBe(true);
});
