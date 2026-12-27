import type { ReactNode } from "react";

import styles from "./button.module.css";

type ButtonProps = { children: ReactNode; onClick: () => void; disabled?: boolean; quiet?: boolean };

export function Button({ children, onClick, disabled = false, quiet = false }: ButtonProps) {
  return (
    <button type="button" className={quiet ? styles["quiet"] : styles["main"]} disabled={disabled} onClick={onClick}>
      {children}
    </button>
  );
}
