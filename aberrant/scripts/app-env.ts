import { join } from "node:path";
import { toolEnv } from "./env";

/**
 * The one environment a scenario or launcher gives an app it starts, rooted in a throwaway `home`.
 *
 * XDG_DATA_HOME is deliberately not isolated: neither the app (under ABERRANT_HOME) nor Ghostty reads it, while an
 * agent started in a tab installs itself under it and re-points the user's real `~/.local/bin` shims there.
 * `app-env.test.ts` fails any script that builds this environment itself.
 *
 * `aberrantHome: false` is for headless CLI runs (`+show-config`, `+validate-config`) that resolve config from XDG only.
 * `extra` wins over the defaults; an `undefined` value removes the variable from the child.
 */
export function appEnv(home: string, { token, aberrantHome = true, extra }: {
  token?: string;
  aberrantHome?: boolean;
  extra?: Record<string, string | undefined>;
} = {}): NodeJS.ProcessEnv {
  return {
    ...toolEnv,
    ABERRANT_HOME: aberrantHome ? home : undefined,
    ABERRANT_HARNESS_TOKEN: token,
    XDG_CONFIG_HOME: join(home, "config"),
    XDG_STATE_HOME: join(home, "state"),
    XDG_CACHE_HOME: join(home, "cache"),
    // Foundation resolves ~/Library from this, so Ghostty's Application Support config is the empty <home>/user one.
    CFFIXED_USER_HOME: join(home, "user"),
    LLVM_PROFILE_FILE: join(home, "%p.profraw"),
    // An explicit path would replace the aberrant config the app should find on its own.
    GHOSTTY_CONFIG_PATH: undefined,
    ABERRANT_SOCKET: undefined,
    ABERRANT_TAB_ID: undefined,
    ABERRANT_TAB_TOKEN: undefined,
    ...extra,
  };
}
