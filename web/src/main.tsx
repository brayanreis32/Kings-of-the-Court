import React from "react";
import ReactDOM from "react-dom/client";
import { HashRouter } from "react-router-dom";
import App from "./App";
import { AuthProvider } from "./lib/auth";
import "./styles.css";

// Invitation / password-recovery links arrive as #access_token=...&type=invite|recovery.
// Remember that the user must set a password, then let supabase-js consume the token.
const h = window.location.hash;
if (h.includes("access_token") && /type=(invite|recovery|signup)/.test(h)) {
  sessionStorage.setItem("kotc_need_password", "1");
}

if ("serviceWorker" in navigator && import.meta.env.PROD) {
  navigator.serviceWorker.register("./sw.js").catch(() => undefined);
}

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>
    <AuthProvider>
      <HashRouter>
        <App />
      </HashRouter>
    </AuthProvider>
  </React.StrictMode>
);
