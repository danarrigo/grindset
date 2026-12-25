"use client";

import Lenis from "lenis";
import { useEffect } from "react";

export const smoothScrollOptions = { autoRaf: true, anchors: true, lerp: 0.1, stopInertiaOnNavigate: true } as const;

export function SmoothScroll() {
  useEffect(() => {
    const lenis = new Lenis(smoothScrollOptions);
    return () => lenis.destroy();
  }, []);
  return null;
}
