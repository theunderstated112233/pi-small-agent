/**
 * small-agent: helps small (~9B) models work on their own in Pi without
 * spending much context. Adds one tool (ask_user); everything else is hooks,
 * which cost no context.
 *
 *   output-cap.ts   trim long bash/web_fetch output, keep the full text in a file
 *   stuck-nudge.ts  after repeated failures, tell the model to search the error
 *   guards.ts       sudo guard + confirmation for destructive commands
 *   ask-user.ts     minimal ask_user tool
 *   llama-window.ts keep llama.cpp context windows current (for compaction)
 *
 * Settings: ~/.pi/agent/small-agent.json (see config.ts and README.md).
 */
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { registerAskUser } from "./ask-user.ts";
import { agentDir, loadConfig } from "./config.ts";
import { registerGuards } from "./guards.ts";
import { registerLlamaWindow } from "./llama-window.ts";
import { registerOutputCap } from "./output-cap.ts";
import { registerStuckNudge } from "./stuck-nudge.ts";

const MACHINE_MAX_BYTES = 12 * 1024;

function machineSection(path: string): string {
	const intro = `Machine notes file: ${path}. Add facts about this machine and the user's devices there.`;
	if (!existsSync(path)) return `${intro} It does not exist yet; create it when you learn the first fact.`;
	try {
		let text = readFileSync(path, "utf8").trim();
		if (Buffer.byteLength(text, "utf8") > MACHINE_MAX_BYTES) {
			text = `${text.slice(0, MACHINE_MAX_BYTES)}\n[... cut: the file is over ${MACHINE_MAX_BYTES / 1024} KB; tidy it up ...]`;
		}
		return `${intro}\n\n${text}`;
	} catch (err) {
		return `${intro} (could not read it: ${(err as Error).message})`;
	}
}

export default function (pi: ExtensionAPI) {
	const { config, error } = loadConfig();

	// pi-searxng reads SEARXNG_URL on every search; an explicit env var still wins.
	if (config.searxngUrl && !process.env.SEARXNG_URL) process.env.SEARXNG_URL = config.searxngUrl;

	// Order matters for tool_result: trim the output first, then append the nudge.
	registerOutputCap(pi, config);
	if (config.stuckNudge.enabled) registerStuckNudge(pi, config);
	registerGuards(pi, config);
	registerAskUser(pi);
	if (config.llamaWindowSync) registerLlamaWindow(pi);

	pi.on("before_agent_start", async (event) => {
		const sections = event.systemPromptOptions.sections;

		// Pi's prompt has no date, so models assume their training year ("latest release 2025").
		const today = new Date().toLocaleDateString("en-CA"); // YYYY-MM-DD, local time
		sections.current_date =
			`Today is ${today}. Your training data is older than this; use this date when judging what is "latest" or "current".`;

		// Per-machine facts live outside the portable AGENTS.md. Re-read every run so notes
		// the model adds take effect immediately.
		sections.machine = machineSection(config.machineFile ?? join(agentDir(), "MACHINE.md"));
	});

	if (error) {
		pi.on("session_start", async (_event, ctx) => ctx.ui.notify(`small-agent: ${error}`, "warning"));
	}
}
