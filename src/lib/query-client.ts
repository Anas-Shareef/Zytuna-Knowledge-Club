import { QueryClient } from "@tanstack/react-query";

import { shouldRetryQuery } from "@/lib/finance-errors";

/**
 * One client per request keeps SSR data from leaking between requests.
 * Retries are limited to failures that can change: network and 5xx. A 401/403/404
 * is returned to the UI immediately so it can show sign-in or PermissionDenied.
 */
export function createAppQueryClient() {
  return new QueryClient({
    defaultOptions: {
      queries: {
        retry: shouldRetryQuery,
        staleTime: 30_000,
        refetchOnWindowFocus: false,
      },
      mutations: {
        retry: false,
      },
    },
  });
}
