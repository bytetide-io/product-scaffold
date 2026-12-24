import { getToken } from "./session";

const base = import.meta.env.VITE_API_URL ?? "http://127.0.0.1:3300";

export class ApiError extends Error {
  constructor(readonly status: number) {
    super(`API request failed (${status})`);
  }
}

async function request(path: string, init: RequestInit = {}, token?: string | null): Promise<unknown> {
  const headers = new Headers(init.headers);
  if (token) headers.set("Authorization", `Bearer ${token}`);
  const response = await fetch(base + path, { ...init, headers });
  if (!response.ok) throw new ApiError(response.status);
  return response.json();
}

export const readPublic = (path: string) => request(path);
export const readAsReviewer = (path: string) => request(path, {}, getToken());

export const command = (name: string, body: object) =>
  request(
    `/rpc/${name}`,
    { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) },
    getToken(),
  );
