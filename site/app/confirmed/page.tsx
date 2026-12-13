import type { Metadata } from "next";
import { DocPage } from "@/components/chrome";
import { ConfirmationStatus } from "./status";

export const metadata: Metadata = { title: "Email confirmation" };

export default function Confirmed() {
  return (
    <DocPage title="Email confirmation">
      <ConfirmationStatus />
      <p className="mt-10 text-[14px]">This page stores nothing and never signs you in.</p>
    </DocPage>
  );
}
