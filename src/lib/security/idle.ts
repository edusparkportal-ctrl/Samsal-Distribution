/** Admin inactivity policy: signed out after 5 minutes without activity. Shared by the middleware (server) and the browser guard. */
export const IDLE_MS = 5 * 60 * 1000;
export const IDLE_WARN_MS = 60 * 1000; // warning shown this long before sign-out
export const IDLE_GRACE_MS = 15 * 1000; // server-side tolerance for clock and network delay
export const IDLE_COOKIE = "samsal_admin_seen";
export const IDLE_STORAGE_KEY = "samsal_admin_last_activity";
