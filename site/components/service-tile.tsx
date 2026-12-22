import type { CSSProperties } from "react";
import { logoHref, type Service } from "@/lib/services";

export function ServiceTile({ service, className = "", index = 0 }: { service: Service; className?: string; index?: number }) {
  const { name, color, logo, darkLogo } = service;
  return (
    <span
      data-service={name}
      className={`service-tile ${darkLogo ? "text-[#17181a]" : "text-white"} ${className}`}
      style={{ "--color": color, "--index": index } as CSSProperties}
    >
      {logo === false ? (
        name[0]
      ) : (
        <svg viewBox="0 0 24 24" aria-hidden="true">
          <use href={logoHref(service)} />
        </svg>
      )}
    </span>
  );
}
