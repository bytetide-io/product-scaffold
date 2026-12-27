import { useQueryClient } from "@tanstack/react-query";
import { useState } from "react";
import { useTranslation } from "react-i18next";

import { MyApprovals } from "../features/approvals/my-approvals";
import { PublicApprovals } from "../features/approvals/public-approvals";
import { getToken, signOut } from "../shared/session";
import { Button } from "../shared/ui/button";
import styles from "./app.module.css";

export function App() {
  const { t } = useTranslation();
  const client = useQueryClient();
  const [signedIn, setSignedIn] = useState(getToken() !== null);
  function leave() {
    signOut();
    client.clear();
    setSignedIn(false);
  }
  return (
    <main className={styles["page"]}>
      <h1>{t("title")}</h1>
      <PublicApprovals />
      {signedIn ? <MyApprovals /> : <p>{t("signIn")}</p>}
      {signedIn && (
        <Button quiet onClick={leave}>
          {t("signOut")}
        </Button>
      )}
    </main>
  );
}
