"use client";

// Scroll scrubbing without a library: one passive scroll listener for the page, throttled to
// one animation frame, writes each tracked section's progress (0 → 1) to a CSS variable.
// Reversible by construction. With reduced motion the CSS pins --p at 1, so every picture is
// complete and nothing moves.
import { useEffect, useRef, type ReactNode, type CSSProperties } from "react";

const tracked = new Set<HTMLElement>();
let queued = false;
function update() {
  queued = false;
  const vh = window.innerHeight;
  tracked.forEach((el) => {
    const r = el.getBoundingClientRect();
    // 0 when the section's top reaches the bottom of the screen, 1 when its middle reaches 35% height
    const p = Math.min(1, Math.max(0, (vh - r.top) / (vh * 0.65 + r.height * 0.5)));
    el.style.setProperty("--p", p.toFixed(3));
  });
}
function onScroll() {
  if (!queued) {
    queued = true;
    requestAnimationFrame(update);
  }
}

export default function Scrub({ children, className, style, as = "div" }: { children: ReactNode; className?: string; style?: CSSProperties; as?: "div" | "figure" }) {
  const ref = useRef<HTMLElement>(null);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    if (tracked.size === 0) {
      window.addEventListener("scroll", onScroll, { passive: true });
      window.addEventListener("resize", onScroll);
    }
    tracked.add(el);
    onScroll();
    return () => {
      tracked.delete(el);
      if (tracked.size === 0) {
        window.removeEventListener("scroll", onScroll);
        window.removeEventListener("resize", onScroll);
      }
    };
  }, []);
  const Tag = as as "div";
  return (
    <Tag ref={ref as React.RefObject<HTMLDivElement>} data-scrub="" className={className} style={style}>
      {children}
    </Tag>
  );
}
