import { QueryClient, QueryClientProvider, useQuery } from "@tanstack/react-query";
import i18n from "i18next";
import { createRoot } from "react-dom/client";
import { initReactI18next, useTranslation } from "react-i18next";

import { parseApprovals, selection, type Approval } from "./approvals.generated";

async function loadApprovals(): Promise<Approval[]> {
  const api = import.meta.env.VITE_API_URL ?? "http://127.0.0.1:3300";
  const response = await fetch(`${api}/approvals?select=${selection}`);
  if (!response.ok) throw new Error(`Approvals request failed (${response.status})`);
  return parseApprovals(await response.json());
}

function Approvals() {
  const { t } = useTranslation();
  const approvals = useQuery({ queryKey: ["approvals"], queryFn: loadApprovals });
  return (
    <main>
      <h1>{t("title")}</h1>
      {approvals.isPending && <p role="status">{t("loading")}</p>}
      {approvals.isError && <p role="alert">{t("error")}</p>}
      {approvals.data?.length === 0 && <p>{t("empty")}</p>}
      {approvals.data && approvals.data.length > 0 && (
        <ul>
          {approvals.data.map((approval) => (
            <li key={approval.id}>
              {approval.title} <strong>{t(`state.${approval.state}`, { defaultValue: approval.state })}</strong>
            </li>
          ))}
        </ul>
      )}
    </main>
  );
}

await i18n.use(initReactI18next).init({
  lng: "en",
  fallbackLng: "en",
  resources: {
    en: {
      translation: {
        title: "Approvals",
        loading: "Loading approvals…",
        empty: "No approvals yet.",
        error: "Could not load approvals.",
        state: { pending: "Pending", approved: "Approved" },
      },
    },
  },
});

createRoot(document.getElementById("root")!).render(
  <QueryClientProvider client={new QueryClient()}>
    <Approvals />
  </QueryClientProvider>,
);
