"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useState } from "react";
import Mark from "./Mark";

const LINKS = [
  { href: "/", label: "Overview" },
  { href: "/live", label: "Live" },
  { href: "/simulation", label: "Simulation" },
  { href: "/docs", label: "Docs" },
];

function readTheme(): "paper" | "night" {
  if (typeof document === "undefined") return "paper";
  return document.documentElement.dataset.theme === "night" ? "night" : "paper";
}

export default function Nav() {
  const path = usePathname() || "/";
  const [open, setOpen] = useState(false);
  const [theme, setTheme] = useState<"paper" | "night">("paper");

  useEffect(() => setTheme(readTheme()), []);
  useEffect(() => setOpen(false), [path]);

  const toggle = () => {
    const next = theme === "night" ? "paper" : "night";
    document.documentElement.dataset.theme = next;
    try {
      localStorage.setItem("vane-theme", next);
    } catch {
      /* storage can be unavailable; the choice then lasts for this page */
    }
    setTheme(next);
  };

  return (
    <header className="nav">
      <div className="nav-in">
        <Link href="/" className="brand" aria-label="VANE, overview">
          <Mark size={30} decorative />
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/brand/vane-wordmark.png" alt="" width={708} height={156} />
        </Link>
        <nav aria-label="Primary" className={"nav-links" + (open ? " open" : "")} id="primary-nav">
          {LINKS.map((l) => {
            const on = l.href === "/" ? path === "/" : path.startsWith(l.href);
            return (
              <Link key={l.href} href={l.href} aria-current={on ? "page" : undefined}>
                {l.label}
              </Link>
            );
          })}
        </nav>
        <div className="nav-side">
          <span className="badge" title="Every transaction and value here is on the Ethereum Sepolia testnet, with test tokens">
            <svg width="8" height="8" viewBox="0 0 8 8" aria-hidden="true">
              <path d="M4 0.5 L7.5 4 L4 7.5 L0.5 4 Z" fill="var(--warn)" />
            </svg>
            Sepolia<span className="long">&nbsp;testnet · test tokens</span>
          </span>
          <button
            type="button"
            className="iconbtn"
            onClick={toggle}
            aria-label={theme === "night" ? "Switch to the paper theme" : "Switch to the night watch theme"}
            aria-pressed={theme === "night"}
          >
            <svg width="14" height="14" viewBox="0 0 14 14" aria-hidden="true">
              <circle cx="7" cy="7" r="5.5" fill="none" stroke="currentColor" strokeWidth="1.2" />
              <path d="M7 1.5 A5.5 5.5 0 0 1 7 12.5 Z" fill="currentColor" />
            </svg>
          </button>
          <a className="textlink gh" href="https://github.com/PrazwalR/Vane" rel="noreferrer">
            GitHub ↗
          </a>
          <button
            type="button"
            className="iconbtn menu-btn"
            aria-expanded={open}
            aria-controls="primary-nav"
            aria-label={open ? "Close menu" : "Open menu"}
            onClick={() => setOpen((o) => !o)}
          >
            <svg width="16" height="12" viewBox="0 0 16 12" aria-hidden="true">
              {open ? <path d="M2 1 L14 11 M14 1 L2 11" stroke="currentColor" strokeWidth="1.3" /> : <path d="M0 1 H16 M0 6 H16 M0 11 H16" stroke="currentColor" strokeWidth="1.3" />}
            </svg>
          </button>
        </div>
      </div>
    </header>
  );
}
