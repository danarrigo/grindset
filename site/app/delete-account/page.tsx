import type { Metadata } from "next";
import { DocPage } from "@/components/chrome";
import { DeleteForm } from "./delete-form";

export const metadata: Metadata = { title: "Delete your account" };

export default function DeleteAccount() {
  return (
    <DocPage title="Delete your account">
      <p>
        In the app: <strong>Settings &gt; Account &amp; cloud &gt; Delete account</strong>. If you no longer have the app, sign in below instead.
      </p>
      <p>
        This permanently deletes your Grindset account and everything synced to it: rules, focus history and usage from every device. It
        happens immediately and cannot be undone. Nothing is kept afterwards.
      </p>
      <p>
        If you never created an account, Grindset only ever stored your data on your own devices. <strong>Reset this device</strong> in
        Settings removes it. On Android, uninstalling the app does too. On Windows, uninstalling keeps it on the PC, so reset first.
      </p>
      <DeleteForm />
      <p className="mt-10 text-[14px]">Your email and password go only to Grindset’s sign-in server. Nothing is stored here.</p>
    </DocPage>
  );
}
