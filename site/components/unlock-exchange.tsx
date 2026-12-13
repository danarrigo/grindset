const examples = [
  {
    ask: "Just 5 minutes of YouTube, I deserve it.",
    allow: false,
    verdict: "Denied",
    reply: "A video can wait until your focus session ends.",
  },
  {
    ask: "I need the lecture video for today's problem set.",
    allow: true,
    verdict: "Allowed · 25 min",
    reply: "Okay, 25 minutes for that lecture.",
  },
  {
    ask: "Checking one LinkedIn message from a recruiter.",
    allow: true,
    verdict: "Allowed · 2 min",
    reply: "Okay, 2 minutes for that message.",
  },
];

export function UnlockExchange() {
  return (
    <figure className="rounded-[20px] border border-line bg-panel p-5 shadow-[0_1px_2px_rgb(0_0_0/0.04),0_18px_40px_-24px_rgb(0_0_0/0.25)] sm:p-6">
      <figcaption className="mb-4 flex items-center justify-between text-[13px] text-faint">
        <span>Asking to unlock, examples</span>
        <span>Judged by AI</span>
      </figcaption>
      <ol className="divide-y divide-line">
        {examples.map((e) => (
          <li key={e.ask} className="py-4 first:pt-0 last:pb-0">
            <p className="rounded-[14px] bg-ground px-4 py-3 text-[16px] font-medium leading-snug">“{e.ask}”</p>
            <div className="mt-3 flex gap-3 pl-1">
              <span aria-hidden="true" className={`mt-[7px] size-2.5 shrink-0 rounded-full ${e.allow ? "bg-go" : "bg-stop"}`} />
              <p className="text-[15px] leading-snug">
                <span className={`mb-0.5 block text-[12px] font-semibold uppercase tracking-[0.06em] ${e.allow ? "text-go" : "text-stop"}`}>
                  {e.verdict}
                </span>
                <span className="text-muted">{e.reply}</span>
              </p>
            </div>
          </li>
        ))}
      </ol>
    </figure>
  );
}
