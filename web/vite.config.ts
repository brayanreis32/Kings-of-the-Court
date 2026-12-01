import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// Relative base + HashRouter: works on GitHub Pages under /<repo>/ and on any static host.
export default defineConfig({
  base: "./",
  plugins: [react()],
  build: { outDir: "dist", sourcemap: false, chunkSizeWarningLimit: 900 },
});
