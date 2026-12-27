import i18n from "i18next";
import { initReactI18next } from "react-i18next";

import { en as approvals } from "../features/approvals/strings";
import { en as app } from "./strings";

// Each feature owns its strings. Add its namespace here.
export const english = { app, approvals };

export async function startTranslations(): Promise<void> {
  await i18n.use(initReactI18next).init({ lng: "en", fallbackLng: "en", defaultNS: "app", resources: { en: english } });
}
