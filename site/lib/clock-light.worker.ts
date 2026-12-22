import { ClockLight, type LightFrame } from "@/lib/clock-light";

export type LightRequest =
  | { canvas: OffscreenCanvas; detail: number }
  | { width: number; height: number; scale: number; frame: LightFrame };

export type LightReply = "ready" | "drawn" | "failed";

const reply = (message: LightReply) => self.postMessage(message);

let light: ClockLight | null = null;

self.onmessage = ({ data }: MessageEvent<LightRequest>) => {
  try {
    if ("canvas" in data) {
      data.canvas.addEventListener("webglcontextlost", () => reply("failed"));
      light = ClockLight.create(data.canvas, data.detail);
      reply(light ? "ready" : "failed");
      return;
    }
    light?.resize(data.width, data.height, data.scale);
    light?.render(data.frame);
    reply("drawn");
  } catch (error) {
    console.warn("Clock light is off:", error);
    reply("failed");
  }
};
