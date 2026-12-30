export const API_ERRORS = [
  "challenge",
  "closed",
  "consent",
  "email",
  "expired",
  "invalid",
  "limit",
  "link",
  "unavailable",
] as const;

export type ApiError = (typeof API_ERRORS)[number];

export interface ApiResult {
  error?: ApiError;
  leave?: string;
  ok?: boolean;
}

/** Posts JSON to our own API. A broken connection reads as `unavailable`. */
export const post = async (
  path: string,
  body: Record<string, string | boolean>
): Promise<ApiResult> => {
  try {
    const response = await fetch(path, {
      body: JSON.stringify(body),
      headers: { "content-type": "application/json" },
      method: "POST",
    });

    // SAFETY: the endpoint lives in this repository and always answers with this shape.
    return (await response.json()) as ApiResult;
  } catch {
    return { error: "unavailable" };
  }
};
