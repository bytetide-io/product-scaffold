// Generated with make contracts from the views in the api schema. Columns must be non-null.

export type ApprovalsRow = {
  id: string;
  title: string;
  state: string;
};

export const approvalsPath = "/approvals?select=id,title,state";

export function parseApprovals(rows: unknown): ApprovalsRow[] {
  if (!Array.isArray(rows) || !rows.every(row => row &&
    typeof row.id === "string" &&
    typeof row.title === "string" &&
    typeof row.state === "string")) {
    throw new Error("Invalid approvals response");
  }
  return rows;
}

export type MyApprovalsRow = {
  id: string;
  title: string;
  state: string;
  events: string[];
};

export const myApprovalsPath = "/my_approvals?select=id,title,state,events";

export function parseMyApprovals(rows: unknown): MyApprovalsRow[] {
  if (!Array.isArray(rows) || !rows.every(row => row &&
    typeof row.id === "string" &&
    typeof row.title === "string" &&
    typeof row.state === "string" &&
    Array.isArray(row.events) && row.events.every((item: unknown) => typeof item === "string"))) {
    throw new Error("Invalid my_approvals response");
  }
  return rows;
}
