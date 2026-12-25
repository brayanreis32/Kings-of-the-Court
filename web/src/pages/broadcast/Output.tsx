import { useEffect, useState } from "react";
import { useBroadcast } from "../../lib/broadcast";
import { Graphics } from "./Graphics";
import "@fontsource/oswald/latin-600.css";
import "@fontsource/oswald/latin-700.css";
import "./graphics.css";

/** The page used as "Browser source" in OBS / vMix: transparent, no login. */
export function OutputPage({ outputKey, preview }: { outputKey: string; preview: boolean }) {
  const valid = /^[0-9a-f-]{36}$/i.test(outputKey);
  const { data, missing, serverNow } = useBroadcast(valid ? outputKey : null);
  const [scale, setScale] = useState(1);
  useEffect(() => {
    document.documentElement.classList.add("g-page");
    const fit = () => setScale(Math.min(window.innerWidth / 1920, window.innerHeight / 1080));
    fit(); window.addEventListener("resize", fit);
    return () => { window.removeEventListener("resize", fit); document.documentElement.classList.remove("g-page"); };
  }, []);
  return (
    <div className={`g-root${preview ? " preview" : ""}`}>
      <div className="g-fit" style={{ transform: `translate(-50%, -50%) scale(${scale})` }}>
        {data ? <Graphics d={data} serverNow={serverNow} /> : missing || !valid ? <div className="g-dead">Link da transmissão trocado. Copie o novo no painel.</div> : null}
      </div>
    </div>
  );
}
