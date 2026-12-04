/**
 * Output cap: trims long bash / web_fetch results so one command cannot fill a
 * small model's context. The full text is saved to a file and the model is told
 * the path, so nothing is lost; it can grep or read the file with offset/limit.
 *
 * bash keeps the start, the end (where errors usually are) and error-looking lines
 * from the middle. web_fetch keeps the start of the page.
 */
import { mkdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { formatSize, truncateLine, type ExtensionAPI } from "@earendil-works/pi-coding-agent";
import type { SmallAgentConfig } from "./config.ts";

const IMPORTANT = [
	/error|fail|fatal|panic|exception|traceback|denied|refused|not found|no such|cannot|unable|invalid|timed? ?out|segfault|oops|warn/i,
	/^\s*at\s+\S+/, // stack frames
	/\bE\d{3,}\b|\berrno\b|\bcode[ =:]+-?\d+/i, // error codes
];
const MAX_LINE_CHARS = 400;
/** Larger saved outputs are not re-read; Pi's own (tail) truncation is used instead. */
const FULL_READ_LIMIT = 32 * 1024 * 1024;

function isImportant(line: string): boolean {
	return IMPORTANT.some((re) => re.test(line));
}

function clip(line: string): string {
	return line.length > MAX_LINE_CHARS ? truncateLine(line, MAX_LINE_CHARS).text : line;
}

/** Shrinks a list of lines from the middle until it fits maxBytes. */
function fitBytes(lines: string[], maxBytes: number): string[] {
	let out = lines;
	while (out.length > 4 && Buffer.byteLength(out.join("\n"), "utf8") > maxBytes) {
		const cut = Math.max(1, Math.floor(out.length * 0.1));
		const mid = Math.floor(out.length / 2);
		out = [...out.slice(0, mid - Math.floor(cut / 2)), ...out.slice(mid + Math.ceil(cut / 2))];
	}
	return out;
}

export function trimBash(lines: string[], maxLines: number): string[] {
	const head = Math.floor(maxLines * 0.2);
	const tail = Math.floor(maxLines * 0.55);
	const middleBudget = maxLines - head - tail;
	const middle = lines.slice(head, lines.length - tail);
	const kept = middle.filter(isImportant).slice(0, middleBudget);
	const dropped = middle.length - kept.length;
	return [
		...lines.slice(0, head),
		`[... ${dropped} lines omitted; ${kept.length} error-looking lines from this part kept below ...]`,
		...kept,
		...(kept.length ? ["[... end of kept lines ...]"] : []),
		...lines.slice(lines.length - tail),
	];
}

export function trimHead(lines: string[], maxLines: number): string[] {
	return [...lines.slice(0, maxLines - 1), `[... ${lines.length - maxLines + 1} more lines ...]`];
}

export function registerOutputCap(pi: ExtensionAPI, config: SmallAgentConfig) {
	const { tools, maxLines, maxBytes } = config.outputCap;
	let counter = 0;

	pi.on("tool_result", async (event, ctx) => {
		if (!tools.includes(event.toolName)) return;
		const textParts = event.content.filter((c) => c.type === "text") as { type: "text"; text: string }[];
		let text = textParts.map((c) => c.text).join("\n");
		if (text.split("\n").length <= maxLines && Buffer.byteLength(text, "utf8") <= maxBytes) return;

		// When Pi's bash truncated (it keeps only the last 2000 lines / 50KB), it saved the
		// complete output to a file. Trim from that, so errors in the dropped part are found.
		let fullPath = (event.details as { fullOutputPath?: string } | undefined)?.fullOutputPath;
		if (fullPath) {
			try {
				if (statSync(fullPath).size <= FULL_READ_LIMIT) {
					const status = text.match(/\n(Command (?:exited|terminated|timed out)[^\n]*)\s*$/)?.[1];
					text = readFileSync(fullPath, "utf8").replace(/\n+$/, "") + (status ? `\n\n${status}` : "");
				}
			} catch {
				// Keep Pi's truncated text.
			}
		}
		const lines = text.split("\n");
		const bytes = Buffer.byteLength(text, "utf8");

		if (!fullPath) {
			try {
				const dir = join(tmpdir(), "pi-small-agent", ctx.sessionManager.getSessionId());
				mkdirSync(dir, { recursive: true, mode: 0o700 });
				fullPath = join(dir, `${event.toolName}-${Date.now()}-${++counter}.txt`);
				writeFileSync(fullPath, text, { mode: 0o600 });
			} catch (err) {
				fullPath = `(could not save: ${(err as Error).message})`;
			}
		}

		const clipped = lines.map(clip);
		const trimmed = fitBytes(
			event.toolName === "bash" ? trimBash(clipped, maxLines) : trimHead(clipped, maxLines),
			maxBytes,
		);
		const note =
			`[Output trimmed by the harness: showing ${trimmed.length} of ${lines.length} lines ` +
			`(${formatSize(Buffer.byteLength(trimmed.join("\n"), "utf8"))} of ${formatSize(bytes)}). ` +
			`Full output: ${fullPath} - use grep on it, or read it with offset/limit, if you need more.]`;

		const others = event.content.filter((c) => c.type !== "text");
		return { content: [{ type: "text" as const, text: `${trimmed.join("\n")}\n\n${note}` }, ...others] };
	});
}
