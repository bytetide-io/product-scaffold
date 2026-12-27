import type { ReactNode } from "react";
import { useTranslation } from "react-i18next";

import { Message } from "../../shared/ui/message";
import styles from "./approval-list.module.css";

type Row = { id: string; title: string; state: string };
type ApprovalListProps<T extends Row> = {
  query: { data: T[] | undefined; isPending: boolean };
  actions?: (row: T) => ReactNode;
};

export function ApprovalList<T extends Row>({ query, actions }: ApprovalListProps<T>) {
  const { t } = useTranslation("approvals");
  if (query.isPending) return <Message>{t("loading")}</Message>;
  if (!query.data) return <Message problem>{t("error")}</Message>;
  if (query.data.length === 0) return <Message>{t("empty")}</Message>;
  return (
    <ul className={styles["list"]}>
      {query.data.map((row) => (
        <li key={row.id} className={styles["row"]}>
          <span className={styles["title"]}>{row.title}</span>
          <strong>{t(`state.${row.state}`, { defaultValue: row.state })}</strong>
          {actions?.(row)}
        </li>
      ))}
    </ul>
  );
}
