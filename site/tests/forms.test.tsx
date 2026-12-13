import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, expect, test, vi } from "vitest";
import { ResetForm } from "@/app/reset-password/reset-form";

afterEach(() => {
  cleanup();
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
});

test("a recovery link shows the new-password form and clears the token from the address", async () => {
  window.history.replaceState(null, "", "/reset-password/#access_token=secret-token&type=recovery");
  render(<ResetForm />);
  expect(await screen.findByLabelText("New password")).toBeTruthy();
  expect(window.location.href).not.toContain("secret-token");
});

test("mismatched passwords are caught before anything is sent", async () => {
  const fetch = vi.fn();
  vi.stubGlobal("fetch", fetch);
  window.history.replaceState(null, "", "/reset-password/#access_token=t&type=recovery");
  render(<ResetForm />);
  fireEvent.change(await screen.findByLabelText("New password"), { target: { value: "longenough" } });
  fireEvent.change(screen.getByLabelText("Repeat new password"), { target: { value: "different1" } });
  fireEvent.click(screen.getByRole("button", { name: "Save new password" }));
  expect(await screen.findByText("The two passwords don’t match.")).toBeTruthy();
  expect(fetch).not.toHaveBeenCalled();
});

test("without a link the page asks for an email", () => {
  render(<ResetForm />);
  expect(screen.getByLabelText("Email")).toBeTruthy();
});
