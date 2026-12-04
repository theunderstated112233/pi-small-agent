/**
 * ask_user: a minimal question tool (about 150 tokens of context), using Pi's
 * own select/input dialogs. The user can always type their own answer.
 */
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

const OWN_ANSWER = "Type my own answer...";

export function registerAskUser(pi: ExtensionAPI) {
	pi.registerTool({
		name: "ask_user",
		label: "Ask User",
		description: "Ask the user a question and wait for the answer. Add options when there are clear choices; the user can always type their own answer.",
		promptSnippet: "Ask the user a question and wait for the answer",
		promptGuidelines: [
			"Use ask_user when a decision belongs to the user or you need information only they have. Do not guess those. Do not use ask_user for facts you can find with tools.",
		],
		executionMode: "sequential",
		parameters: Type.Object({
			question: Type.String({ description: "One clear question" }),
			options: Type.Optional(Type.Array(Type.String(), { description: "Choices, if any (2-5)" })),
		}),

		async execute(_id, params, _signal, _onUpdate, ctx) {
			const reply = (text: string) => ({ content: [{ type: "text" as const, text }], details: {} });
			if (!ctx.hasUI) {
				return reply("No user is available to answer. Make a reasonable choice, and state the assumption you made.");
			}

			const options = (params.options ?? []).map((o) => o.trim()).filter(Boolean);
			let answer: string | undefined;
			if (options.length > 0) {
				const choice = await ctx.ui.select(params.question, [...options, OWN_ANSWER]);
				answer = choice === OWN_ANSWER ? await ctx.ui.input(params.question, "") : choice;
			} else {
				answer = await ctx.ui.input(params.question, "");
			}

			if (answer === undefined || answer.trim() === "") {
				return reply("The user closed the question without answering. Do not ask again right away; continue with what you know, or stop and explain what you need.");
			}
			return reply(`User answered: ${answer.trim()}`);
		},
	});
}
