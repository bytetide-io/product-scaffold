import { useQuery } from "@tanstack/react-query";
import { useTranslation } from "react-i18next";

import { Section } from "../../shared/ui/section";
import { ApprovalList } from "./approval-list";
import { publicApprovals } from "./queries";

export function PublicApprovals() {
  const { t } = useTranslation("approvals");
  const query = useQuery(publicApprovals);
  return (
    <Section title={t("public")}>
      <ApprovalList query={query} />
    </Section>
  );
}
