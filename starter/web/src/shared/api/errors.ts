export class ApiError extends Error {
  constructor(readonly status: number) {
    super(`API request failed (${status})`);
  }
}

// The API answered and said no, so nothing changed. After any other failure
// the command may or may not have been applied.
export const isRefusal = (error: unknown) => error instanceof ApiError && error.status < 500;
export const isExpiredSession = (error: unknown) => error instanceof ApiError && error.status === 401;

// Asking again after a refusal gives the same answer.
export const retryUnanswered = (failures: number, error: Error) => !isRefusal(error) && failures < 3;
