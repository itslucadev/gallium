import type { WaitlistEnv } from "../../../server/env";
import { confirmJoin } from "../../../server/waitlist";

export const onRequestPost: PagesFunction<WaitlistEnv> = ({ env, request }) =>
  confirmJoin(request, env, Date.now());
