/**
 * Guards on bash commands, checked before they run.
 *
 * sudo guard: Pi's bash has no terminal, so sudo cannot ask for a password and
 * fails; small models then try workarounds. Instead, pause and let the user
 * run it themselves (and paste the output back), let it through, or refuse.
 *
 * destructive guard: ask before commands that destroy data (dd, mkfs, rm -rf,
 * git reset --hard, ...). Without a UI (print/json mode) both guards refuse.
 */
import { isToolCallEventType, type ExtensionAPI } from "@earendil-works/pi-coding-agent";
import type { SmallAgentConfig, SudoGuardMode } from "./config.ts";

// Start of a command: line start, or after ; & | ( ` $( or a newline.
const CMD = String.raw`(?:^|[;&|(\x60\n]\s*|\$\(\s*)`;

export const SUDO_RE = new RegExp(String.raw`${CMD}(?:\S*/)?(?:sudo|doas|pkexec|run0)(?:\s|$)|${CMD}su(?:\s+-|\s+root|\s+-c|\s*$)`, "m");

export const DESTRUCTIVE: { re: RegExp; what: string }[] = [
	{ re: /\brm\s+(?:-\S*\s+)*-\S*[rRf]/, what: "recursive/forced delete" },
	{ re: /\bdd\b[^;&|\n]*\bof=/, what: "dd writing to a file or device" },
	{ re: /\bmkfs(?:\.\w+)?\b|\bmkswap\b/, what: "creating a filesystem" },
	{ re: /\b(?:wipefs|shred|blkdiscard)\b/, what: "wiping data" },
	{ re: /\b(?:fdisk|sfdisk|gdisk|sgdisk|parted)\b(?![^;&|\n]*\s(?:-l|--list|-d|--dump|-p|--print)\b)/, what: "partitioning" },
	{ re: />\s*\/dev\/(?:sd|mmcblk|nvme|vd|hd)\w*/, what: "writing to a block device" },
	{ re: /\bfind\b[^;&|\n]*\s-delete\b/, what: "find -delete" },
	{ re: /\bgit\s+(?:reset\s+--hard|clean\s+-\S*f|push\s+(?:.*\s)?(?:--force\b|-f\b)|checkout\s+--\s+\.|branch\s+-D)/, what: "discarding git work" },
	{ re: /\b(?:chmod|chown)\s+(?:-\S*\s+)*-\S*R/, what: "recursive permission change" },
];

export function registerGuards(pi: ExtensionAPI, config: SmallAgentConfig) {
	let sudoMode: SudoGuardMode = config.sudoGuard;

	pi.registerCommand("sudo-guard", {
		description: "Show or set the sudo guard for this session: ask | ignore | block",
		handler: async (args, ctx) => {
			const want = args.trim() as SudoGuardMode;
			if (["ask", "ignore", "block"].includes(want)) sudoMode = want;
			ctx.ui.notify(`sudo guard: ${sudoMode}`, "info");
		},
	});

	pi.on("tool_call", async (event, ctx) => {
		if (!isToolCallEventType("bash", event)) return;
		const command = event.input.command;

		if (sudoMode !== "ignore" && SUDO_RE.test(command)) {
			const handOff =
				`This command needs root. Do not try workarounds (sudo -S, other users, editing sudoers). ` +
				`Ask the user to run it in their own terminal, or continue without it.`;
			if (sudoMode === "block" || !ctx.hasUI) return { block: true, reason: `sudo is blocked. ${handOff}` };

			const RUN_MYSELF = "I'll run it myself, then paste the output";
			const ALLOW = "Run it here (only works with passwordless sudo)";
			const SKIP = "Don't run it; tell the agent why";
			const choice = await ctx.ui.select(`The agent wants to run a root command:\n\n  ${command}\n`, [RUN_MYSELF, ALLOW, SKIP]);

			if (choice === ALLOW) return;
			if (choice === RUN_MYSELF) {
				const output = await ctx.ui.editor("Run it in your terminal, then paste the output here (or leave empty):", "");
				return {
					block: true,
					reason: `The user ran this command themselves instead.${output?.trim() ? ` Its output was:\n${output.trim()}` : " They did not paste any output; assume it ran, and check the result if it matters."}`,
				};
			}
			const why = choice === SKIP ? await ctx.ui.input("Reason for the agent (optional):", "") : undefined;
			return { block: true, reason: `The user declined to run this root command.${why?.trim() ? ` Reason: ${why.trim()}` : ""} ${handOff}` };
		}

		if (config.destructiveGuard) {
			const hit = DESTRUCTIVE.find((d) => d.re.test(command));
			if (!hit) return;
			if (!ctx.hasUI) return { block: true, reason: `Blocked: ${hit.what} needs the user's approval, and no user is available.` };
			const ALLOW = "Allow";
			const DENY = "Deny";
			const DENY_NOTE = "Deny, with a note to the agent";
			const choice = await ctx.ui.select(`Destructive command (${hit.what}):\n\n  ${command}\n`, [ALLOW, DENY, DENY_NOTE]);
			if (choice === ALLOW) return;
			const note = choice === DENY_NOTE ? await ctx.ui.input("Note for the agent:", "") : undefined;
			return { block: true, reason: `The user denied this command (${hit.what}).${note?.trim() ? ` Note: ${note.trim()}` : ""}` };
		}
	});
}
