"use client";

import { useEffect, useRef, useState } from "react";
import { Bar } from "@/components/clock";
import { ServiceTile } from "@/components/service-tile";
import { dailyBudget, fullBudget, nextBudget } from "@/lib/demo";
import { socialServices } from "@/lib/services";

/** All 21 social media services using up one shared daily limit. */
export function BudgetWall() {
  const root = useRef<HTMLDivElement>(null);
  const [budget, setBudget] = useState(fullBudget);
  const [playing, setPlaying] = useState(false);

  useEffect(() => {
    if (!root.current || window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const observer = new IntersectionObserver(([entry]) => setPlaying(entry.isIntersecting), { threshold: 0.35 });
    observer.observe(root.current);
    return () => observer.disconnect();
  }, []);

  useEffect(() => {
    if (!playing) return;
    const wait = budget.spent ? 2600 : budget.left === 0 ? 1000 : 820;
    const id = window.setTimeout(() => setBudget(nextBudget), wait);
    return () => window.clearTimeout(id);
  }, [playing, budget]);

  return (
    <div ref={root} data-spent={budget.spent} className="budget-wall">
      <div aria-hidden="true" className="budget-services">
        {socialServices.map((service, index) => (
          <ServiceTile key={service.name} service={service} index={index} className={budget.using === index ? "in-use" : ""} />
        ))}
      </div>
      <Bar done={budget.left / dailyBudget} />
      <p className="clock-meta">
        <strong>Social media</strong>
        <span>{budget.spent ? "Shut until midnight" : `${budget.left} min left today`}</span>
      </p>
    </div>
  );
}
