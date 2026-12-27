import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useTranslation } from "react-i18next";

import { isExpiredSession, isRefusal } from "../../shared/api/errors";
import { Button } from "../../shared/ui/button";
import { Message } from "../../shared/ui/message";
import { Section } from "../../shared/ui/section";
import { ApprovalList } from "./approval-list";
import { assignedApprovals, reviewApproval } from "./queries";

export function MyApprovals() {
  const { t } = useTranslation("approvals");
  const client = useQueryClient();
  const query = useQuery(assignedApprovals);
  const review = useMutation({ ...reviewApproval, onSettled: () => client.invalidateQueries() });
  const expired = isExpiredSession(query.error) || isExpiredSession(review.error);
  return (
    <Section title={t("mine")}>
      {expired ? (
        <Message problem>{t("expired")}</Message>
      ) : (
        <ApprovalList
          query={query}
          actions={(row) =>
            row.events.map((event) => (
              <Button
                key={event}
                disabled={review.isPending}
                onClick={() => {
                  review.mutate({ id: row.id, event, requestKey: crypto.randomUUID() });
                }}
              >
                {t(`event.${event}`, { defaultValue: event })}
              </Button>
            ))
          }
        />
      )}
      {review.isError && !expired && <Message problem>{t(isRefusal(review.error) ? "refused" : "unconfirmed")}</Message>}
    </Section>
  );
}
