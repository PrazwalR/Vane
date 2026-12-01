import type { Metadata, Viewport } from "next";
import "@fontsource-variable/newsreader/opsz.css";
import "@fontsource-variable/newsreader/opsz-italic.css";
import "@fontsource-variable/instrument-sans/index.css";
import "@fontsource/ibm-plex-mono/400.css";
import "@fontsource/ibm-plex-mono/500.css";
import "./globals.css";
import Nav from "../components/Nav";
import Footer from "../components/Footer";

export const metadata: Metadata = {
  metadataBase: new URL("https://vane.prazwal.xyz"),
  title: { default: "VANE — a pool cannot see the wind", template: "%s · VANE" },
  description:
    "A Uniswap v4 hook that reads the informed signal in a pool’s own order flow and shifts its quote, on chain, with no oracle. Research code on Ethereum Sepolia; not audited.",
  icons: { icon: "/brand/vane-icon-512.png", apple: "/brand/vane-icon-180.png" },
  openGraph: {
    title: "VANE — a pool cannot see the wind",
    description: "A Uniswap v4 hook that shifts a pool’s quote from its own order flow. On chain. No oracle.",
    url: "https://vane.prazwal.xyz",
    siteName: "VANE",
    type: "website",
  },
  twitter: { card: "summary_large_image" },
};

export const viewport: Viewport = {
  themeColor: [
    { media: "(prefers-color-scheme: light)", color: "#faf8f3" },
    { media: "(prefers-color-scheme: dark)", color: "#12110d" },
  ],
};

// Runs before first paint so the night watch theme never flashes paper.
const THEME_INIT = `(function(){try{var t=localStorage.getItem('vane-theme');if(!t){t=window.matchMedia('(prefers-color-scheme: dark)').matches?'night':'paper'}document.documentElement.dataset.theme=t}catch(e){document.documentElement.dataset.theme='paper'}})();`;

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en" data-theme="paper" suppressHydrationWarning>
      <head>
        <script dangerouslySetInnerHTML={{ __html: THEME_INIT }} />
      </head>
      <body>
        <a className="skip" href="#main">
          Skip to content
        </a>
        <Nav />
        <div id="main">{children}</div>
        <Footer />
      </body>
    </html>
  );
}
