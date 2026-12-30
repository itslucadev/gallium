import type { WaitlistEnv } from "../../../server/env";
import { leave, showLeavePage } from "../../../server/waitlist";

export const onRequestPost: PagesFunction<WaitlistEnv> = ({ env, request }) =>
  leave(request, env);

export const onRequestGet: PagesFunction<WaitlistEnv> = ({ env, request }) =>
  showLeavePage(request, env);
