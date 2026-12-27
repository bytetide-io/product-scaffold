import { getToken } from "../session";
import { ApiError } from "./errors";
import type { Call, View } from "./generated";

const base = import.meta.env.VITE_API_URL ?? "http://127.0.0.1:3300";

async function request(path: string, init: RequestInit, token: string | null): Promise<unknown> {
  const headers = new Headers(init.headers);
  if (token) headers.set("Authorization", `Bearer ${token}`);
  const response = await fetch(base + path, { ...init, headers });
  if (!response.ok) throw new ApiError(response.status);
  return response.status === 204 ? undefined : response.json();
}

export const readPublic = async <Row>(view: View<Row>, signal: AbortSignal) => view.parse(await request(view.path, { signal }, null));

export const readSignedIn = async <Row>(view: View<Row>, signal: AbortSignal) => view.parse(await request(view.path, { signal }, getToken()));

export async function send<Result>(call: Call<Result>): Promise<Result> {
  const init = { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(call.args) };
  return call.parse(await request(`/rpc/${call.name}`, init, getToken()));
}
