import type { english } from "./i18n";

// Makes a misspelled key a type error.
declare module "i18next" {
  interface CustomTypeOptions {
    defaultNS: "app";
    resources: typeof english;
  }
}
