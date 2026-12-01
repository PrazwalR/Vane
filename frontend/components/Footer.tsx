import Link from "next/link";
import Mark from "./Mark";
import deployments from "../generated/deployments.json";

const HOOK = deployments["11155111"].vaneHook;

export default function Footer() {
  return (
    <footer className="foot">
      <div className="foot-in">
        <div className="row-wrap" style={{ gap: 12 }}>
          <span style={{ color: "var(--ink)" }}>
            <Mark size={22} decorative />
          </span>
          <p>Independent research project on Ethereum Sepolia. Not audited. Not affiliated with Uniswap Labs or the Uniswap Foundation.</p>
        </div>
        <div className="foot-links">
          <Link className="textlink" href="/docs">
            Docs
          </Link>
          <a className="textlink" href="https://github.com/PrazwalR/Vane" rel="noreferrer">
            Source ↗
          </a>
          <a className="textlink" href={`https://sepolia.etherscan.io/address/${HOOK}#code`} rel="noreferrer">
            Verified hook ↗
          </a>
        </div>
      </div>
    </footer>
  );
}
