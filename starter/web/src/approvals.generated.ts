// Generated with make contracts from api.approvals. The sample requires non-null fields.
export type Approval = {
  id: string;
  title: string;
  state: string;
};

export const selection = "id,title,state";

export function parseApprovals(rows: unknown): Approval[] {
  if (!Array.isArray(rows) || !rows.every(row => row &&
    typeof row.id === "string" &&
    typeof row.title === "string" &&
    typeof row.state === "string")) {
    throw new Error("Invalid approval response");
  }
  return rows;
}
