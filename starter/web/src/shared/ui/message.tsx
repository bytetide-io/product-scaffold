import type { ReactNode } from "react";

import styles from "./message.module.css";

// Screen readers announce a status when they are idle and a problem at once.
export function Message({ children, problem = false }: { children: ReactNode; problem?: boolean }) {
  return (
    <p role={problem ? "alert" : "status"} className={problem ? styles["problem"] : styles["status"]}>
      {children}
    </p>
  );
}
