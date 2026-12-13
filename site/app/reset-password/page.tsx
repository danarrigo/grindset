import type { Metadata } from "next";
import { DocPage } from "@/components/chrome";
import { ResetForm } from "./reset-form";

export const metadata: Metadata = { title: "Reset password" };

export default function ResetPassword() {
  return (
    <DocPage title="Reset your password">
      <ResetForm />
      <p className="mt-10 text-[14px]">Your email and password go only to Grindset’s sign-in server. Nothing is stored here.</p>
    </DocPage>
  );
}
