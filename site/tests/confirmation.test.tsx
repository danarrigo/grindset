import { cleanup, render, screen } from "@testing-library/react";
import { StrictMode } from "react";
import { afterEach, expect, test, vi } from "vitest";
import { ConfirmationStatus } from "@/app/confirmed/status";
import { confirmationState } from "@/lib/confirmation";

afterEach(() => {
  cleanup();
  window.history.replaceState(null, "", "/");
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
