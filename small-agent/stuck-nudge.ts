/**
 * Stuck nudge: small models keep trying variations of a failing command instead
 * of looking the error up. After N failed tool calls in a row (or the same bash
 * command run 3 times), a short note is appended to the tool result telling the
 * model to search the exact error, then to step back or ask the user.
 *
 * Successful bash/edit/write calls end a streak. Reads and searches count as
 * neutral, but a search during a streak changes the next nudge.
 */
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import type { SmallAgentConfig } from "./config.ts";

const PROGRESS_TOOLS = new Set(["bash", "edit", "write"]);
const SEARCH_TOOLS = new Set(["web_search", "web_fetch"]);

export function registerStuckNudge(pi: ExtensionAPI, config: SmallAgentConfig) {
	const n = Math.max(2, config.stuckNudge.afterFailures);
	let failures = 0;
	let searched = false;
	let recent: string[] = [];

	const reset = () => {
		failures = 0;
		searched = false;
	};
	pi.on("agent_start", async () => {
		reset();
		recent = [];
	});

	pi.on("tool_result", async (event) => {
		if (SEARCH_TOOLS.has(event.toolName)) searched = true;

		let repeated = false;
		if (event.toolName === "bash") {
			const cmd = String((event.input as { command?: string }).command ?? "").trim().replace(/\s+/g, " ");
			recent = [...recent.slice(-5), cmd];
			repeated = event.isError && recent.filter((c) => c === cmd).length >= 3;
		}

		if (!event.isError) {
			if (PROGRESS_TOOLS.has(event.toolName)) reset();
			return;
		}
		failures++;
		if (failures % n !== 0 && !repeated) return;

		const canSearch = pi.getActiveTools().includes("web_search");
		let advice: string;
		if (failures >= 2 * n) {
			advice =
				`${failures} tool calls in a row have failed. Stop. Tell the user what you tried, what the errors were, ` +
				`and what you think is wrong, then ask how to continue${pi.getActiveTools().includes("ask_user") ? " (use ask_user)" : ""}.`;
		} else if (canSearch && !searched) {
			advice =
				`${repeated ? "You ran the same failing command 3 times." : `${failures} tool calls in a row have failed.`} ` +
				`Do not try another variation yet. Use web_search with the exact error message (the key line, ` +
				`including error codes, driver or package names), open the most relevant result with web_fetch, then continue.`;
		} else {
			advice =
				`${repeated ? "You ran the same failing command 3 times." : `${failures} tool calls in a row have failed.`} ` +
				`Step back: re-read the error, and check your assumptions (paths, versions, permissions, which program ` +
				`is actually running). If you need information or a decision only the user has, ask the user.`;
		}
		searched = false;
		return { content: [...event.content, { type: "text" as const, text: `\n[Harness note] ${advice}` }] };
	});
}
