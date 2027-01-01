import { cleanup, render, screen } from "@testing-library/react";
import { StrictMode } from "react";
import { afterEach, expect, test, vi } from "vitest";
import { ConfirmationStatus } from "@/app/confirmed/status";
import { confirmationState, confirmationToken } from "@/lib/confirmation";
import { project } from "@/lib/supabase";

afterEach(() => {
  cleanup();
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

test("callback distinguishes verified, expired and direct visits", () => {
  expect(confirmationState("?code=not-a-real-code", "").title).toBe("Email confirmed");
  expect(confirmationState("", "#type=signup&access_token=not-a-real-token").title).toBe("Email confirmed");
  expect(confirmationState("", "#error=access_denied&error_code=otp_expired").title).toBe("This link could not be confirmed");
  expect(confirmationState("?code=not-a-real-code&error_description=failed", "").title).toBe("This link could not be confirmed");
  expect(confirmationState("", "").title).toBe("Return to Grindset");
  expect(confirmationState("?code=", "").title).toBe("Return to Grindset");
  expect(confirmationState("", "#type=recovery&access_token=not-a-real-token").title).toBe("Return to Grindset");
});

test("URL input is never reflected in the page text", () => {
  const state = confirmationState("?error_description=%3Cscript%3Esecret-marker%3C/script%3E", "");
  expect(JSON.stringify(state)).not.toContain("secret-marker");
});

test("the page removes both query and fragment and keeps state under StrictMode", async () => {
  window.history.replaceState(null, "", "/confirmed/?code=not-a-real-code#access_token=not-a-real-token");
  const replace = vi.spyOn(window.history, "replaceState");
  render(
    <StrictMode>
      <ConfirmationStatus />
    </StrictMode>,
  );
  expect(await screen.findByText("Email confirmed")).toBeTruthy();
  expect(replace).toHaveBeenCalledWith(null, "", "/confirmed/");
  expect(window.location.href).not.toContain("not-a-real");
  expect(document.body.textContent).not.toContain("not-a-real");
});

test("only a signup link carries a sign-in to end", () => {
  expect(confirmationToken("#type=signup&access_token=t")).toBe("t");
  expect(confirmationToken("#type=recovery&access_token=t")).toBeNull();
  expect(confirmationToken("#type=signup&access_token=")).toBeNull();
  expect(confirmationToken("")).toBeNull();
});

test("the sign-in of a signup link is ended once, whatever the server says", async () => {
  const fetch = vi.fn().mockRejectedValue(new Error("offline"));
  vi.stubGlobal("fetch", fetch);
  window.history.replaceState(null, "", "/confirmed/#type=signup&access_token=not-a-real-token");
  render(
    <StrictMode>
      <ConfirmationStatus />
    </StrictMode>,
  );
  expect(await screen.findByText("Email confirmed")).toBeTruthy();
  expect(fetch).toHaveBeenCalledTimes(1);
  const [url, options] = fetch.mock.calls[0];
  expect(url).toBe(`${project}/auth/v1/logout?scope=local`);
  expect(options.method).toBe("POST");
  expect(options.headers.Authorization).toBe("Bearer not-a-real-token");
  expect(window.location.hash).toBe("");
});

test("a visit without a signup link sends nothing", async () => {
  const fetch = vi.fn();
  vi.stubGlobal("fetch", fetch);
  window.history.replaceState(null, "", "/confirmed/?code=not-a-real-code");
  render(<ConfirmationStatus />);
  expect(await screen.findByText("Email confirmed")).toBeTruthy();
  expect(fetch).not.toHaveBeenCalled();
});
