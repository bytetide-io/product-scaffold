// Generated with make contracts from the api schema. Do not edit. Columns must be non-null.

export type View<Row> = { path: string; parse: (data: unknown) => Row[] };
export type Call<Result> = { name: string; args: object; parse: (data: unknown) => Result };

export type ApprovalsRow = {
  id: string;
  title: string;
  state: string;
};

export const approvals: View<ApprovalsRow> = {
  path: "/approvals?select=id,title,state",
  parse(data) {
    if (!Array.isArray(data) || !data.every(row => row &&
      typeof row.id === "string" &&
      typeof row.title === "string" &&
      typeof row.state === "string")) {
      throw new Error("Invalid approvals response");
    }
    return data;
  },
};

export type MyApprovalsRow = {
  id: string;
  title: string;
  state: string;
  events: string[];
};

export const myApprovals: View<MyApprovalsRow> = {
  path: "/my_approvals?select=id,title,state,events",
  parse(data) {
    if (!Array.isArray(data) || !data.every(row => row &&
      typeof row.id === "string" &&
      typeof row.title === "string" &&
      typeof row.state === "string" &&
      Array.isArray(row.events) && row.events.every((item: unknown) => typeof item === "string"))) {
      throw new Error("Invalid my_approvals response");
    }
    return data;
  },
};

export type ReviewArgs = {
  p_id: string;
  p_event: string;
  p_request_key: string;
};

export const review = (args: ReviewArgs): Call<string> => ({
  name: "review",
  args,
  parse(data) {
    if (!(typeof data === "string")) throw new Error("Invalid review response");
    return data;
  },
});
