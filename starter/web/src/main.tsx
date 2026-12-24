import { QueryClient, QueryClientProvider, useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import i18n from "i18next";
import { useState, type ReactNode } from "react";
import { createRoot } from "react-dom/client";
import { initReactI18next, useTranslation } from "react-i18next";

import { approvalsPath, myApprovalsPath, parseApprovals, parseMyApprovals } from "./api.generated";
import { ApiError, command, readAsReviewer, readPublic } from "./api";
import { getToken, signOut, takeTokenFromUrl } from "./session";

// A refusal from the API is an answer. Only retry when no answer arrived.
const retry = (failures: number, error: Error) => !(error instanceof ApiError) && failures < 3;

type Row = { id: string; title: string; state: string };

function ApprovalList<T extends Row>(props: { query: { data?: T[]; isPending: boolean; isError: boolean }; actions?: (row: T) => ReactNode }) {
  const { t } = useTranslation();
  const { data, isPending, isError } = props.query;
  if (isPending) return <p role="status">{t("loading")}</p>;
  if (isError || !data) return <p role="alert">{t("error")}</p>;
  if (data.length === 0) return <p>{t("empty")}</p>;
  return (
    <ul>
      {data.map((row) => (
        <li key={row.id}>
          {row.title} <strong>{t(`state.${row.state}`, { defaultValue: row.state })}</strong> {props.actions?.(row)}
        </li>
      ))}
    </ul>
  );
}

function PublicApprovals() {
  const query = useQuery({ queryKey: ["approvals"], queryFn: async () => parseApprovals(await readPublic(approvalsPath)), retry });
  return <ApprovalList query={query} />;
}

function MyApprovals({ onSignOut }: { onSignOut: () => void }) {
  const { t } = useTranslation();
  const client = useQueryClient();
  const query = useQuery({
    queryKey: ["my-approvals"],
    queryFn: async () => parseMyApprovals(await readAsReviewer(myApprovalsPath)),
    retry,
  });
  // The key is created once per click, so a retry cannot apply the event twice.
  const review = useMutation({
    mutationFn: (input: { p_id: string; p_event: string; p_request_key: string }) => command("review", input),
    retry,
    onSettled: () => client.invalidateQueries(),
  });
  const expired = [query.error, review.error].some((error) => error instanceof ApiError && error.status === 401);
  return (
    <section>
      <h2>{t("mine")}</h2>
      {expired ? (
        <p role="alert">{t("expired")}</p>
      ) : (
        <>
          <ApprovalList
            query={query}
            actions={(row) =>
              row.events.map((event) => (
                <button
                  key={event}
                  disabled={review.isPending}
                  onClick={() => review.mutate({ p_id: row.id, p_event: event, p_request_key: crypto.randomUUID() })}
                >
                  {t(`event.${event}`, { defaultValue: event })}
                </button>
              ))
            }
          />
          {review.isError && <p role="alert">{t("refused")}</p>}
        </>
      )}
      <button onClick={onSignOut}>{t("signOut")}</button>
    </section>
  );
}

function App() {
  const { t } = useTranslation();
  const client = useQueryClient();
  const [signedIn, setSignedIn] = useState(getToken() !== null);
  function leave() {
    signOut();
    client.removeQueries({ queryKey: ["my-approvals"] });
    setSignedIn(false);
  }
  return (
    <main>
      <h1>{t("title")}</h1>
      <PublicApprovals />
      {signedIn ? <MyApprovals onSignOut={leave} /> : <p>{t("signIn")}</p>}
    </main>
  );
}

takeTokenFromUrl();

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
        mine: "Assigned to you",
        signIn: "Sign in to review approvals. For local development, run make dev-session.",
        signOut: "Sign out",
        expired: "Your session has expired. Sign in again.",
        refused: "The approval was not changed. Check its current state and try again.",
        event: { approve: "Approve" },
        state: { pending: "Pending", approved: "Approved" },
      },
    },
  },
});

createRoot(document.getElementById("root")!).render(
  <QueryClientProvider client={new QueryClient()}>
    <App />
  </QueryClientProvider>,
);
