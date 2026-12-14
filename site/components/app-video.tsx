"use client";

import { useEffect, useRef } from "react";

export function AppVideo({
  name,
  label,
  width,
  height,
}: {
  name: string;
  label: string;
  width: number;
  height: number;
}) {
  const video = useRef<HTMLVideoElement>(null);

  useEffect(() => {
    const element = video.current;
    if (!element) return;
    const reduce = window.matchMedia("(prefers-reduced-motion: reduce)");
    if (reduce.matches) return;
    const observer = new IntersectionObserver(
      ([entry]) => {
        if (entry.isIntersecting) void element.play().catch(() => {});
        else element.pause();
      },
      { threshold: 0.35 },
    );
    observer.observe(element);
    return () => observer.disconnect();
  }, []);

  return (
    <figure
      className="app-video mx-auto overflow-hidden rounded-[18px] bg-surface"
      style={{ maxWidth: `calc((100svh - 200px) * ${width / height})` }}
    >
      <div aria-hidden="true" className="flex items-center justify-between border-b border-line bg-surface-alt px-4 py-2.5">
        <span className="flex items-center gap-2 text-[12px] font-medium text-muted">
          <svg width="14" height="14" viewBox="0 0 32 32">
            <rect width="32" height="32" rx="7.2" fill="#1c1c1e" />
            <g fill="#fff">
              <rect x="8" y="7" width="16" height="4" />
              <rect x="8" y="7" width="4" height="18" />
              <rect x="8" y="21" width="16" height="4" />
              <rect x="20" y="15" width="4" height="10" />
            </g>
            <rect x="15" y="15" width="9" height="4" fill="#30d158" />
          </svg>
          Grindset
        </span>
        <span className="flex items-center gap-4 text-faint">
          <svg width="10" height="10" viewBox="0 0 12 12">
            <path d="M2 6h8" stroke="currentColor" strokeWidth="1.2" />
          </svg>
          <svg width="10" height="10" viewBox="0 0 12 12">
            <rect x="2.5" y="2.5" width="7" height="7" rx="1" fill="none" stroke="currentColor" strokeWidth="1.2" />
          </svg>
          <svg width="10" height="10" viewBox="0 0 12 12">
            <path d="m2.5 2.5 7 7m0-7-7 7" stroke="currentColor" strokeWidth="1.2" />
          </svg>
        </span>
      </div>
      <video
        ref={video}
        className="block w-full bg-surface-alt"
        style={{ aspectRatio: `${width} / ${height}` }}
        width={width}
        height={height}
        src={`/videos/${name}.mp4`}
        poster={`/videos/${name}.jpg`}
        muted
        loop
        playsInline
        preload="metadata"
        aria-label={label}
      />
    </figure>
  );
}
