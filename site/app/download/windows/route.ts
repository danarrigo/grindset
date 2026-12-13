import { releasesPage, windowsInstaller } from "@/lib/release";

export const revalidate = 300;

export async function GET() {
  try {
    const response = await fetch("https://api.github.com/repos/danarrigo/grindset-releases/releases/latest", {
      headers: { Accept: "application/vnd.github+json" },
      next: { revalidate: 300 },
    });
    if (response.ok) {
      const installer = windowsInstaller(await response.json());
      if (installer) return Response.redirect(installer, 302);
    }
  } catch {}
  return Response.redirect(releasesPage, 302);
}
