"use client";

// A quiet marker of where the camera is in the story, in the left gutter. Hidden on smaller
// screens, and decorative: the acts have their own headings.
import { useEffect, useState } from "react";

const ACTS = ["I", "II", "III", "IV", "V", "VI", "VII"];

export default function ActRail() {
  const [cur, setCur] = useState<number>(-1);
  useEffect(() => {
    const io = new IntersectionObserver(
      (entries) => {
        for (const en of entries) {
          if (!en.isIntersecting) continue;
          const id = en.target.id;
          setCur(id.startsWith("act-") ? Number(id.slice(4)) - 1 : -1);
        }
      },
      { rootMargin: "-45% 0px -50% 0px" },
    );
    ["hero", ...ACTS.map((_, i) => `act-${i + 1}`), "final"].forEach((id) => {
      const el = document.getElementById(id);
      if (el) io.observe(el);
    });
    return () => io.disconnect();
  }, []);
  return (
    <div className="rail" aria-hidden="true" style={{ opacity: cur >= 0 ? 1 : 0 }}>
      {ACTS.map((a, i) => (
        <span key={a} className={i === cur ? "on" : undefined}>
          {i > 0 ? <i style={{ marginBottom: 10 }} /> : null}
          {a}
        </span>
      ))}
    </div>
  );
}
