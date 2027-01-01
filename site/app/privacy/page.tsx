import type { Metadata } from "next";
import { DocPage } from "@/components/chrome";

export const metadata: Metadata = { title: "Privacy policy" };

export default function Privacy() {
  return (
    <DocPage title="Privacy policy">
      <>
    <p>Last updated 1 January 2027. This policy covers the Grindset apps for Android and Windows, the Grindset browser extension and this website.</p>

    <h2>The short version</h2>
    <ul>
      <li>Grindset works without an account. Without one, everything stays on your device.</li>
      <li>It records which app or website was in use and for how long. Its records never include what is on your screen, what you type, page titles or full web addresses.</li>
      <li>No ads and no tracking in the apps. Your data is never sold or shared for advertising.</li>
    </ul>

    <h2>What Grindset stores on your device</h2>
    <p>When you turn on activity tracking, Grindset stores the identifier of the app in use, such as <code>com.google.android.youtube</code>, or the website&apos;s domain, such as <code>youtube.com</code>, with the times it was in use. It also stores your rules, focus and break history, time you marked as study, settings and, for about a week, the reasons you gave for unlocking something. Grindset uses this to show your activity, enforce limits and block the apps and sites you chose.</p>
    <p>When the browser extension blocks a page, the blocked tab keeps that page&apos;s full address in its own address, after the <code>#</code>, so it can take you back there once the block ends or an AI gives you a few minutes. That address stays in your browser, which may keep it in its own history. The extension sends Grindset only the website&apos;s domain.</p>

    <h2>Android permissions</h2>
    <ul>
      <li><strong>Usage access</strong>: to know which app is in front, so rules and limits can apply.</li>
      <li><strong>Display over other apps</strong>: to cover a blocked app with Grindset&apos;s block screen.</li>
      <li><strong>Accessibility, optional and only in the Google Play edition</strong>: called "instant blocking". If you turn it on, Android tells Grindset the moment a different app opens, so a blocked app is covered at once instead of a second or two later. Grindset only reads the name of the app that opened. It does not read screen content, see what you type, or tap or change anything on your behalf. This information stays on your device and is used only for blocking. You can turn it off any time in Android&apos;s Accessibility settings.</li>
      <li><strong>Notifications and alarms</strong>: to tell you when a focus session or break ends.</li>
    </ul>

    <h2>Optional account and sync</h2>
    <p>If you create an account, Grindset stores your email address and a password. The sign-in service handles the password, and Grindset never sees it. Grindset also syncs this data between your devices: rules, focus and break history, app and website identifiers with usage times, which app or website each AI pass opened and for which period, which app or website you marked as study and when, your time zone, your settings for Lock hours, strict mode and earned time, and, for each device, a label such as "Android device" and when it last synced. This data is stored with <a href="https://supabase.com/privacy">Supabase</a>, in Sydney, Australia, and sent encrypted. Only your account can read it. Usage times are deleted from the server after 30 days, and each device keeps its own copy.</p>

    <h2>Asking AI for a few minutes, optional</h2>
    <p>The block screen of an app or website lets you ask an AI for a few minutes in it. Grindset sends anything only when you tap Ask AI for a few minutes and send a reason. It then sends that reason to <a href="https://www.deepseek.com/">DeepSeek</a>, an AI service in China, which decides whether to open the app or site and for how many minutes, up to 60. The request also includes the app or website&apos;s name, such as "open linkedin.com for a few minutes", why it is blocked, such as "during Lock hours", your local time and how many times you unlocked today. Grindset does not send your account email, activity or rules. Grindset does not store your reasons on its server. For each check it keeps only the time, whether it was allowed, for which app or website, for how many minutes and which AI pass used it. This limits how many checks an account can make and makes sure each pass was allowed. DeepSeek&apos;s <a href="https://cdn.deepseek.com/policies/en-US/deepseek-privacy-policy.html">privacy policy</a> covers what it receives. If you never ask, nothing is sent.</p>

    <h2>Website logos</h2>
    <p>To show a website&apos;s logo, for example in your rules, in Activity or where you pick apps and sites, Grindset asks that website directly for its icon, like a browser visiting its home page. The request carries no account or activity data. No third-party icon service is used.</p>

    <h2>Update checks</h2>
    <p>While they run, the Windows app and the Android app from our website ask grindset.now whether a newer version exists, at most once a day. You can also check yourself in Settings. The request carries no account data, activity data or identifier. Like any web request, it shows your IP address to the website&apos;s host, <a href="https://vercel.com/legal/privacy-policy">Vercel</a>. Vercel passes the request on to GitHub Pages (<code>danarrigo.github.io</code>), where the version file is kept. The Google Play edition does not check daily, because Google Play updates it. Downloading an update opens your browser, and nothing installs by itself. Downloads come from GitHub Releases, so <a href="https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement">GitHub</a> sees your IP address when you download Grindset or open its release page.</p>
    <p>The browser extension tells the Windows app its own version, so the app can say when it is out of date. This stays on your computer.</p>


    <h2>This website</h2>
    <p>grindset.now counts visits with <a href="https://www.cloudflare.com/web-analytics/">Cloudflare Web Analytics</a>. It sets no cookies and stores nothing on your device. It records page views with the browser, country and referring site, without identifying you. The pages for resetting a password or deleting an account send what you type only to Grindset&apos;s sign-in server.</p>
    <h2>Deleting your data</h2>
    <ul>
      <li><strong>Account</strong>: Settings &gt; Account &amp; cloud &gt; Delete account, or <a href="/delete-account/">delete it on the web</a>. Your account and all synced data are deleted immediately.</li>
      <li><strong>This device</strong>: Settings &gt; Reset this device. On Android, uninstalling the app deletes it too. On Windows, uninstalling keeps your data on the PC, so reset first.</li>
      <li><strong>Export</strong>: Settings &gt; Export data saves a copy for you first, if you want one.</li>
    </ul>

    <h2>Children</h2>
    <p>Grindset is not directed at children under 13.</p>

    <h2>Changes and contact</h2>
    <p>If this policy changes, the date above changes and the app&apos;s release notes say so. Questions: <a href="mailto:daniel.manurung.dev@gmail.com">daniel.manurung.dev@gmail.com</a>.</p>
  </>
    </DocPage>
  );
}
