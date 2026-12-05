/**
 * Keep a llama.cpp model's context window current.
 *
 * Pi's built-in llama.cpp provider stores each model's window (the loaded n_ctx, else
 * the preset's -c) and sessions start from that stored copy. Only /login and /llama
 * fetch it again; `pi update --models` does not. Change a preset's context size, or
 * let the router pick one when it loads the model, and Pi keeps the old number, so
 * percentage-based compaction (pi-auto-compact) and Pi's own trigger aim at the
 * wrong window.
 *
 * When the session's model is from llama.cpp, this asks the router again (a local
 * GET, a few ms): at session start, when the model changes, and after the first turn,
 * when the first request may have just loaded the model. If the window changed, it
 * switches the session to the refreshed model (same id; the default is not touched).
 */
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

const PROVIDER = "llama.cpp";
const TIMEOUT_MS = 3000;

export function registerLlamaWindow(pi: ExtensionAPI) {
	let switching = false;
	let checkedAfterFirstTurn = false;

	const sync = async (ctx: ExtensionContext) => {
		const model = ctx.model;
		if (switching || model?.provider !== PROVIDER || process.env.PI_OFFLINE) return;
		try {
			const result = await ctx.modelRegistry.refresh({
				providers: [PROVIDER],
				allowNetwork: true,
				signal: AbortSignal.timeout(TIMEOUT_MS),
			});
			if (result.aborted || result.errors.has(PROVIDER)) return; // router unreachable: keep what Pi has
			const fresh = ctx.modelRegistry.find(PROVIDER, model.id);
			if (!fresh || fresh.contextWindow === model.contextWindow) return;
			switching = true;
			try {
				if (!(await pi.setModel(fresh))) return;
			} finally {
				switching = false;
			}
			if (ctx.hasUI) {
				ctx.ui.notify(
					`llama.cpp ${model.id}: context window ${model.contextWindow} → ${fresh.contextWindow}`,
					"info",
				);
			}
		} catch {
			// Never let a catalog check break the session.
		}
	};

	pi.on("session_start", async (_event, ctx) => {
		checkedAfterFirstTurn = false;
		await sync(ctx);
	});
	pi.on("model_select", async (_event, ctx) => {
		await sync(ctx);
	});
	pi.on("turn_end", async (_event, ctx) => {
		if (checkedAfterFirstTurn) return;
		checkedAfterFirstTurn = true;
		await sync(ctx);
	});
}
