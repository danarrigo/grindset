import { GMark } from "@/components/chrome";

export type TaskState = "" | "running" | "active";

/** The three caption buttons in the corner of a drawn window. */
export function Caption() {
  return (
    <span className="recordings-caption">
      <svg viewBox="0 0 10 10" fill="none" stroke="currentColor">
        <path d="M0 5h10" />
      </svg>
      <svg viewBox="0 0 10 10" fill="none" stroke="currentColor">
        <rect x=".5" y=".5" width="9" height="9" rx="1.4" />
      </svg>
      <svg viewBox="0 0 10 10" fill="none" stroke="currentColor">
        <path d="m.4.4 9.2 9.2m0-9.2L.4 9.6" />
      </svg>
    </span>
  );
}

/** A drawn Discord window, opened from the taskbar before the block steps in. */
export function DiscordWindow() {
  return (
    <div className="recordings-window recordings-discord" aria-hidden="true">
      <div className="recordings-title">
        <img src="/logos/discord.png" alt="" />
        Discord
        <Caption />
      </div>
      <svg viewBox="0 0 780 508" preserveAspectRatio="xMinYMid slice">
        <rect width="780" height="508" fill="#313338" />
        <rect width="66" height="508" fill="#1e1f22" />
        <rect x="66" width="206" height="508" fill="#2b2d31" />
        <rect x="11" y="14" width="44" height="44" rx="14" fill="#5865f2" />
        <g fill="#313338">
          <circle cx="33" cy="92" r="22" />
          <circle cx="33" cy="146" r="22" />
          <circle cx="33" cy="200" r="22" />
          <circle cx="33" cy="254" r="22" />
        </g>
        <rect x="74" y="108" width="190" height="32" rx="5" fill="#404249" />
        <g fill="#4e5058">
          <rect x="86" y="22" width="112" height="11" rx="5.5" />
          <rect x="86" y="84" width="64" height="7" rx="3.5" />
          <rect x="86" y="119" width="98" height="10" rx="5" fill="#dbdee1" />
          <rect x="86" y="155" width="78" height="10" rx="5" />
          <rect x="86" y="189" width="116" height="10" rx="5" />
          <rect x="86" y="223" width="88" height="10" rx="5" />
          <rect x="86" y="275" width="58" height="7" rx="3.5" />
          <rect x="86" y="306" width="104" height="10" rx="5" />
          <rect x="86" y="340" width="70" height="10" rx="5" />
        </g>
        <path d="M272 48h508" stroke="#232428" strokeWidth="2" />
        <rect x="294" y="20" width="96" height="11" rx="5.5" fill="#dbdee1" />
        <circle cx="314" cy="110" r="20" fill="#f0b232" />
        <rect x="348" y="94" width="76" height="10" rx="5" fill="#dbdee1" />
        <rect x="348" y="116" width="330" height="10" rx="5" fill="#4e5058" />
        <circle cx="314" cy="184" r="20" fill="#23a55a" />
        <rect x="348" y="168" width="58" height="10" rx="5" fill="#dbdee1" />
        <rect x="348" y="190" width="386" height="10" rx="5" fill="#4e5058" />
        <rect x="348" y="210" width="214" height="10" rx="5" fill="#4e5058" />
        <circle cx="314" cy="278" r="20" fill="#eb459e" />
        <rect x="348" y="262" width="92" height="10" rx="5" fill="#dbdee1" />
        <rect x="348" y="284" width="248" height="10" rx="5" fill="#4e5058" />
        <circle cx="314" cy="352" r="20" fill="#f0b232" />
        <rect x="348" y="336" width="76" height="10" rx="5" fill="#dbdee1" />
        <rect x="348" y="358" width="300" height="10" rx="5" fill="#4e5058" />
        <rect x="288" y="442" width="476" height="44" rx="8" fill="#383a40" />
        <rect x="336" y="459" width="150" height="10" rx="5" fill="#6d6f78" />
      </svg>
    </div>
  );
}

/** A Windows 11 style taskbar. Its clock agrees with the recording. */
export function Taskbar({
  grindset,
  discord,
  hover,
  pressed,
  time,
  date,
}: {
  grindset: TaskState;
  discord: TaskState;
  hover: boolean;
  pressed: boolean;
  time: string;
  date: string;
}) {
  return (
    <div className="recordings-taskbar" aria-hidden="true">
      <div className="recordings-apps">
        <span className="recordings-task">
          <svg viewBox="0 0 24 24" fill="currentColor">
            <path d="M3.5 3.5h8v8h-8zM12.5 3.5h8v8h-8zM3.5 12.5h8v8h-8zM12.5 12.5h8v8h-8z" />
          </svg>
        </span>
        <span className="recordings-task recordings-extra">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round">
            <circle cx="10.5" cy="10.5" r="6.5" />
            <path d="m15.4 15.4 5.1 5.1" />
          </svg>
        </span>
        <span className="recordings-task recordings-extra" data-state="running">
          <svg viewBox="0 0 24 24">
            <rect width="24" height="24" rx="5.4" fill="#1f6feb" />
            <path
              d="m9 7.5-4.5 4.5L9 16.5m6-9 4.5 4.5-4.5 4.5"
              fill="none"
              stroke="#fff"
              strokeWidth="2.1"
              strokeLinecap="round"
              strokeLinejoin="round"
            />
          </svg>
        </span>
        <span className="recordings-task recordings-extra" data-state="running">
          <img src="/logos/spotify.png" alt="" />
        </span>
        <span className="recordings-task" data-state={discord} data-hover={hover} data-pressed={pressed}>
          <img src="/logos/discord.png" alt="" />
        </span>
        <span className="recordings-task" data-state={grindset}>
          <GMark />
        </span>
      </div>
      <div className="recordings-tray">
        <svg className="recordings-extra" viewBox="0 0 16 16" fill="none" stroke="currentColor" strokeWidth="1.3" strokeLinecap="round" strokeLinejoin="round">
          <path d="m4 10 4-4 4 4" />
        </svg>
        <GMark className="recordings-extra" />
        <svg viewBox="0 0 16 16" fill="none" stroke="currentColor" strokeWidth="1.3" strokeLinecap="round">
          <path d="M1.6 6.4a9.2 9.2 0 0 1 12.8 0M3.9 8.8a6 6 0 0 1 8.2 0M6.1 11.1a2.8 2.8 0 0 1 3.8 0" />
          <circle cx="8" cy="13" r=".7" fill="currentColor" stroke="none" />
        </svg>
        <svg className="recordings-extra" viewBox="0 0 16 16" fill="none" stroke="currentColor" strokeWidth="1.3" strokeLinecap="round" strokeLinejoin="round">
          <path d="M2 6.2h2.2L7.6 3.4v9.2L4.2 9.8H2zM10 6.2a2.6 2.6 0 0 1 0 3.6M12 4.4a5.2 5.2 0 0 1 0 7.2" />
        </svg>
        <svg viewBox="0 0 16 16">
          <rect x="1.2" y="4.6" width="12" height="7" rx="1.9" fill="none" stroke="currentColor" strokeWidth="1.2" />
          <rect x="2.9" y="6.3" width="7" height="3.6" rx=".7" fill="currentColor" />
          <path d="M14.8 7v2.2" stroke="currentColor" strokeWidth="1.3" strokeLinecap="round" />
        </svg>
        <span className="recordings-clock">
          <span>{time}</span>
          <br />
          <span>{date}</span>
        </span>
      </div>
    </div>
  );
}

/** Drawn like the pointer in the recordings, which takes over where this one stops. */
export function Pointer({ at }: { at?: "start" | "icon" | "cover" }) {
  return (
    <svg className="recordings-pointer" data-at={at} viewBox="0 0 20 32" aria-hidden="true">
      <path
        d="M0 0 18 16.6H10.4L15.6 28.5 11.6 30.2 6.6 18.5 0 24Z"
        fill="#111113"
        stroke="#fff"
        strokeWidth="4.2"
        strokeLinejoin="round"
        paintOrder="stroke"
      />
    </svg>
  );
}
