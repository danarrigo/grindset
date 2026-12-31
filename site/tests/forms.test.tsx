import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { StrictMode } from "react";
import { afterEach, expect, test, vi } from "vitest";
import { ResetForm } from "@/app/reset-password/reset-form";
import { Status, useAction } from "@/components/status-form";

afterEach(() => {
  cleanup();
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
});

test("a recovery link shows the new-password form under StrictMode and clears the token from the address", async () => {
  window.history.replaceState(null, "", "/reset-password/#access_token=secret-token&type=recovery");
  render(
    <StrictMode>
      <ResetForm />
    </StrictMode>,
  );
  expect(await screen.findByLabelText("New password")).toBeTruthy();
  expect(window.location.href).not.toContain("secret-token");
});

test("callback error hash shows an error message and the email form without reflecting URL text", async () => {
  window.history.replaceState(null, "", "/reset-password/#error=access_denied&error_code=otp_expired&error_description=secret-marker");
  render(
    <StrictMode>
      <ResetForm />
    </StrictMode>,
  );
  expect(await screen.findByText(/expired or was already used/i)).toBeTruthy();
  expect(screen.getByLabelText("Email")).toBeTruthy();
  expect(window.location.hash).toBe("");
  expect(document.body.textContent).not.toContain("secret-marker");
});

test("401 clears token back to the email form while 500 keeps the new-password form", async () => {
  const fetch = vi
    .fn()
    .mockResolvedValueOnce({ ok: false, status: 500, json: async () => ({}) })
    .mockResolvedValueOnce({ ok: false, status: 401, json: async () => ({}) });
  vi.stubGlobal("fetch", fetch);
  window.history.replaceState(null, "", "/reset-password/#access_token=t&type=recovery");
  render(<ResetForm />);

  fireEvent.change(await screen.findByLabelText("New password"), { target: { value: "longenough" } });
  fireEvent.change(screen.getByLabelText("Repeat new password"), { target: { value: "longenough" } });
  fireEvent.click(screen.getByRole("button", { name: "Save new password" }));
  expect(await screen.findByText(/server had a problem/i)).toBeTruthy();
  expect(screen.getByLabelText("New password")).toBeTruthy();

  fireEvent.click(screen.getByRole("button", { name: "Save new password" }));
  expect(await screen.findByText(/expired or was already used/i)).toBeTruthy();
  expect(await screen.findByLabelText("Email")).toBeTruthy();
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

test("useAction prevents double-submit and recovers busy state if work throws", async () => {
  let resolveFirst!: (value: { ok: boolean; message: string }) => void;
  const firstWork = vi.fn(() => new Promise<{ ok: boolean; message: string }>((r) => { resolveFirst = r; }));
  const failingWork = vi.fn(() => Promise.reject(new Error("boom")));

  function Harness() {
    const { status, busy, run } = useAction();
    return (
      <div>
        <button type="button" onClick={() => void run(firstWork, "Working…")}>Run</button>
        <button type="button" onClick={() => void run(failingWork, "Failing…")}>Fail</button>
        <span data-testid="busy">{String(busy)}</span>
        <Status text={status} />
      </div>
    );
  }

  render(<Harness />);
  fireEvent.click(screen.getByText("Run"));
  fireEvent.click(screen.getByText("Run"));
  expect(firstWork).toHaveBeenCalledTimes(1);
  expect(screen.getByTestId("busy").textContent).toBe("true");

  resolveFirst({ ok: false, message: "Done once" });
  expect(await screen.findByText("Done once")).toBeTruthy();
  expect(screen.getByTestId("busy").textContent).toBe("false");

  fireEvent.click(screen.getByText("Fail"));
  expect(await screen.findByText("Something went wrong. Please try again.")).toBeTruthy();
  expect(screen.getByTestId("busy").textContent).toBe("false");
});

test("a saved password ends every sign-in and leaves no form to send the token again", async () => {
  const fetch = vi.fn().mockResolvedValue({ ok: true, status: 200, json: async () => ({}) });
  vi.stubGlobal("fetch", fetch);
  window.history.replaceState(null, "", "/reset-password/#access_token=t&type=recovery");
  render(<ResetForm />);
  fireEvent.change(await screen.findByLabelText("New password"), { target: { value: "longenough" } });
  fireEvent.change(screen.getByLabelText("Repeat new password"), { target: { value: "longenough" } });
  fireEvent.click(screen.getByRole("button", { name: "Save new password" }));
  expect(await screen.findByText(/Password changed/)).toBeTruthy();
  expect(fetch.mock.calls.map(([url]) => String(url).split("/auth/v1/")[1])).toEqual(["user", "logout?scope=global"]);
  expect(screen.queryByLabelText("New password")).toBeNull();
  expect(screen.queryByLabelText("Email")).toBeNull();
});
