import { ChevronIcon } from "@/components/chrome";
import { unlockPresets } from "@/lib/demo";

export function UnlockExchange() {
  return (
    <figure className="apple-tile rounded-[28px] bg-surface p-6 sm:p-8">
      <figcaption className="mb-5 flex items-center justify-between text-[13px] font-medium text-faint">
        <span>Asking to unlock, examples</span>
        <span>Judged by AI</span>
      </figcaption>
      <ol className="divide-y divide-line">
        {unlockPresets.map((example) => (
          <li key={example.id} className="py-5 first:pt-0 last:pb-0">
            <p className="text-[16px] font-medium leading-[1.4] tracking-[-0.01em] text-ink">“{example.ask}”</p>
            <div className="mt-2.5 flex items-baseline gap-2.5 text-[15px] leading-[1.5]">
              <span
                aria-hidden="true"
                className={`relative top-[-1px] inline-block size-2 shrink-0 rounded-full ${
                  example.allow ? "bg-go" : "bg-stop"
                }`}
              />
              <p>
                <span className={`font-semibold ${example.allow ? "text-go" : "text-stop"}`}>{example.verdict}.</span>{" "}
                <span className="text-muted">{example.reply}</span>
              </p>
            </div>
          </li>
        ))}
      </ol>
      <div className="mt-6 border-t border-line pt-4">
        <a
          href="#ai-gate"
          className="inline-flex items-center gap-1 text-[14px] font-semibold text-go no-underline hover:underline"
        >
          Try your own excuse below
          <ChevronIcon />
        </a>
      </div>
    </figure>
  );
}
