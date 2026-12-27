import "../shared/ui/tokens.css";

import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { StrictMode } from "react";
import { createRoot } from "react-dom/client";

import { retryUnanswered } from "../shared/api/errors";
import { takeTokenFromUrl } from "../shared/session";
import { App } from "./app";
import { startTranslations } from "./i18n";

takeTokenFromUrl();
await startTranslations();

const client = new QueryClient({ defaultOptions: { queries: { retry: retryUnanswered } } });
const root = document.getElementById("root");
if (!root) throw new Error("index.html has no #root element");
createRoot(root).render(
  <StrictMode>
    <QueryClientProvider client={client}>
      <App />
    </QueryClientProvider>
  </StrictMode>,
);
