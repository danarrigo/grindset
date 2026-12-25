import { render } from "@testing-library/react";
import { expect, test, vi } from "vitest";

const destroy = vi.fn();
const created: unknown[] = [];

vi.mock("lenis", () => ({
  default: class {
    constructor(options: unknown) {
      created.push(options);
    }
    destroy = destroy;
  },
}));

test("SmoothScroll starts Lenis once with native touch and reduced motion respected, and stops it on unmount", async () => {
  const { SmoothScroll } = await import("@/components/smooth-scroll");
  const view = render(<SmoothScroll />);
  expect(created).toEqual([{ autoRaf: true, anchors: true, lerp: 0.1, stopInertiaOnNavigate: true }]);
  const options = created[0] as Record<string, unknown>;
  expect(options.syncTouch).toBeUndefined();
  expect(options.respectReducedMotion).toBeUndefined();
  view.unmount();
  expect(destroy).toHaveBeenCalledTimes(1);
});
