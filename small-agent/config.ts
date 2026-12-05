/**
 * Settings for small-agent, read once at startup from ~/.pi/agent/small-agent.json.
 * Every key is optional; missing keys use DEFAULTS.
 */
import { existsSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

export type SudoGuardMode = "ask" | "ignore" | "block";

export interface SmallAgentConfig {
	/** ask = pause and let the user decide, ignore = let sudo through, block = always refuse. */
	sudoGuard: SudoGuardMode;
	/** Ask before dd/mkfs/rm -rf/git reset --hard and similar. */
	destructiveGuard: boolean;
	outputCap: {
		/** Tools whose results get trimmed. */
		tools: string[];
		maxLines: number;
		maxBytes: number;
	};
	stuckNudge: {
		enabled: boolean;
		/** Failed tool calls in a row before the first nudge. */
		afterFailures: number;
	};
	/** Re-read a llama.cpp model's context window from the router (see llama-window.ts). */
	llamaWindowSync: boolean;
	/** Default for pi-searxng's SEARXNG_URL when the env var is not set. */
	searxngUrl?: string;
	/** Per-machine facts added to the prompt. Default: <agent dir>/MACHINE.md */
	machineFile?: string;
}

export const DEFAULTS: SmallAgentConfig = {
	sudoGuard: "ask",
	destructiveGuard: true,
	outputCap: { tools: ["bash", "web_fetch"], maxLines: 150, maxBytes: 8 * 1024 },
	stuckNudge: { enabled: true, afterFailures: 3 },
	llamaWindowSync: true,
};

export function agentDir(): string {
	return process.env.PI_CODING_AGENT_DIR?.trim() || join(homedir(), ".pi", "agent");
}

export function configPath(): string {
	return join(agentDir(), "small-agent.json");
}

export function loadConfig(): { config: SmallAgentConfig; error?: string } {
	const path = configPath();
	if (!existsSync(path)) return { config: structuredClone(DEFAULTS) };
	try {
		const raw = JSON.parse(readFileSync(path, "utf8"));
		return {
			config: {
				...DEFAULTS,
				...raw,
				outputCap: { ...DEFAULTS.outputCap, ...raw.outputCap },
				stuckNudge: { ...DEFAULTS.stuckNudge, ...raw.stuckNudge },
			},
		};
	} catch (err) {
		return { config: structuredClone(DEFAULTS), error: `${path}: ${(err as Error).message} (using defaults)` };
	}
}
