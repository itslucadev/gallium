import type { WaitlistEnv } from "../../../server/env";
import { requestJoin } from "../../../server/waitlist";

export const onRequestPost: PagesFunction<WaitlistEnv> = ({ env, request }) =>
  requestJoin(request, env, Date.now());
