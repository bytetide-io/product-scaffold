// Holds the user's token for this tab. Replace takeTokenFromUrl with your
// identity provider's sign in. PostgreSQL decides what the token may do.
const key = "session-token";

export function takeTokenFromUrl(): void {
  const token = new URLSearchParams(location.hash.slice(1)).get("token");
  if (!token) return;
  sessionStorage.setItem(key, token);
  history.replaceState(null, "", location.pathname + location.search);
}

export const getToken = () => sessionStorage.getItem(key);

export function signOut(): void {
  sessionStorage.removeItem(key);
}
