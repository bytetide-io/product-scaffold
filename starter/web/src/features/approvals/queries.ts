import { mutationOptions, queryOptions } from "@tanstack/react-query";

import { readPublic, readSignedIn, send } from "../../shared/api/client";
import { retryUnanswered } from "../../shared/api/errors";
import { approvals, myApprovals, review } from "../../shared/api/generated";

export const publicApprovals = queryOptions({
  queryKey: ["approvals", "public"],
  queryFn: ({ signal }) => readPublic(approvals, signal),
});

export const assignedApprovals = queryOptions({
  queryKey: ["approvals", "assigned"],
  queryFn: ({ signal }) => readSignedIn(myApprovals, signal),
});

// The caller creates the request key once per click, so a retry cannot apply the event twice.
export const reviewApproval = mutationOptions({
  mutationFn: (input: { id: string; event: string; requestKey: string }) =>
    send(review({ p_id: input.id, p_event: input.event, p_request_key: input.requestKey })),
  retry: retryUnanswered,
});
