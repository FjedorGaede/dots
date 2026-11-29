/**
 * Handoff to new session - transfer context to a new focused session.
 *
 * Based on pi's official examples/extensions/handoff.ts. Additions:
 * - Command is /handoff-new-session (makes clear that a NEW session starts).
 * - The prompt gets a note about the parent session.
 * - Tool `read_parent_session` lets the new session look things up in the
 *   old one. Only active when the current session has a parent.
 *
 * Usage:
 *   /handoff-new-session now implement this for teams as well
 *   /handoff-new-session execute phase one of the plan
 *
 * The generated prompt appears as a draft in the editor for review/editing.
 */

import { existsSync, readFileSync } from "node:fs";
import type { AgentMessage } from "@earendil-works/pi-agent-core";
import { type Message, uuidv7 } from "@earendil-works/pi-ai";
import type { ExtensionAPI, SessionEntry } from "@earendil-works/pi-coding-agent";
import {
	BorderedLoader,
	convertToLlm,
	parseSessionEntries,
	serializeConversation,
} from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

const TOOL_NAME = "read_parent_session";
const MAX_OUTPUT_CHARS = 30_000;

const SYSTEM_PROMPT = `You are a context transfer assistant. Given a conversation history and the user's goal for a new thread, generate a focused prompt that:

1. Summarizes relevant context from the conversation (decisions made, approaches taken, key findings)
2. Lists any relevant files that were discussed or modified
3. Clearly states the next task based on the user's goal
4. Is self-contained - the new thread should be able to proceed without the old conversation

Format your response as a prompt the user can send to start the new thread. Be concise but include all necessary context. Do not include any preamble like "Here's the prompt" - just output the prompt itself.

Example output format:
## Context
We've been working on X. Key decisions:
- Decision 1
- Decision 2

Files involved:
- path/to/file1.ts
- path/to/file2.ts

## Task
[Clear description of what to do next based on user's goal]`;

function entryToMessage(entry: SessionEntry): AgentMessage | undefined {
	if (entry.type === "message") {
		return entry.message;
	}
	if (entry.type === "compaction") {
		return {
			role: "compactionSummary",
			summary: entry.summary,
			tokensBefore: entry.tokensBefore,
			timestamp: new Date(entry.timestamp).getTime(),
		};
	}
	return undefined;
}

function getHandoffMessages(branch: SessionEntry[]): AgentMessage[] {
	let compactionIndex = -1;
	for (let i = branch.length - 1; i >= 0; i--) {
		if (branch[i].type === "compaction") {
			compactionIndex = i;
			break;
		}
	}
	if (compactionIndex < 0) {
		return branch.map(entryToMessage).filter((message) => message !== undefined);
	}

	const compaction = branch[compactionIndex];
	const firstKeptIndex =
		compaction.type === "compaction" ? branch.findIndex((entry) => entry.id === compaction.firstKeptEntryId) : -1;
	const compactedBranch = [
		compaction,
		...(firstKeptIndex >= 0 ? branch.slice(firstKeptIndex, compactionIndex) : []),
		...branch.slice(compactionIndex + 1),
	];
	return compactedBranch.map(entryToMessage).filter((message) => message !== undefined);
}

function parentNote(parentFile: string | undefined): string {
	if (!parentFile) return "";
	return `\n\n---\nThis session was started via handoff. The previous session is the parent: ${parentFile}\nIf details are missing, use the \`${TOOL_NAME}\` tool to search it.`;
}

/** Serialize each message of the parent session's active branch separately. */
function loadParentMessages(parentFile: string): string[] {
	const entries = parseSessionEntries(readFileSync(parentFile, "utf8"));
	const sessionEntries = entries.filter((e) => e.type !== "session") as SessionEntry[];
	const byId = new Map(sessionEntries.map((e) => [e.id, e]));
	// Walk from the last entry back to the root = active branch at handoff time.
	const branch: SessionEntry[] = [];
	let cur: SessionEntry | undefined = sessionEntries[sessionEntries.length - 1];
	while (cur) {
		branch.unshift(cur);
		cur = cur.parentId ? byId.get(cur.parentId) : undefined;
	}
	return branch
		.filter((e) => e.type === "message")
		.map((e) => serializeConversation(convertToLlm([(e as { message: AgentMessage }).message])))
		.filter((text) => text.trim().length > 0);
}

export default function (pi: ExtensionAPI) {
	const getParent = (ctx: { sessionManager: { getHeader(): { parentSession?: string } | null } }) =>
		ctx.sessionManager.getHeader()?.parentSession;

	pi.registerTool({
		name: TOOL_NAME,
		label: "Read Parent Session",
		description:
			"Search the parent session this session was handed off from. With `query`: returns messages containing the text (case-insensitive). Without: returns the last `limit` messages.",
		defaultActive: false,
		promptSnippet: "Look up details in the previous (parent) session after a handoff",
		parameters: Type.Object({
			query: Type.Optional(Type.String({ description: "Text to search for (case-insensitive)" })),
			limit: Type.Optional(Type.Number({ description: "Max messages to return (default 10)" })),
		}),
		execute: async (_id, params, _signal, _onUpdate, ctx) => {
			const parentFile = getParent(ctx);
			if (!parentFile || !existsSync(parentFile)) {
				throw new Error("This session has no readable parent session.");
			}
			const limit = Math.max(1, Math.floor(params.limit ?? 10));
			const all = loadParentMessages(parentFile);
			const q = params.query?.trim().toLowerCase();
			const hits = q ? all.filter((m) => m.toLowerCase().includes(q)) : all;
			const picked = hits.slice(-limit);
			let text = picked.join("\n\n---\n\n");
			if (text.length > MAX_OUTPUT_CHARS) text = `[truncated]\n${text.slice(-MAX_OUTPUT_CHARS)}`;
			const header = `Parent session: ${parentFile}\n${hits.length} matching of ${all.length} messages, showing last ${picked.length}.\n\n`;
			return {
				content: [{ type: "text", text: header + (text || "(no matches)") }],
				details: {},
			};
		},
	});

	// Tool only active when the session has a parent.
	pi.on("session_start", async (_event, ctx) => {
		const active = pi.getActiveTools();
		const has = active.includes(TOOL_NAME);
		if (getParent(ctx) && !has) pi.setActiveTools([...active, TOOL_NAME]);
		if (!getParent(ctx) && has) pi.setActiveTools(active.filter((t) => t !== TOOL_NAME));
	});

	pi.registerCommand("handoff-new-session", {
		description: "Start a NEW session with a generated prompt for the next task (old one stays as parent)",
		handler: async (args, ctx) => {
			if (ctx.mode !== "tui") {
				ctx.ui.notify("handoff requires interactive mode", "error");
				return;
			}

			if (!ctx.model) {
				ctx.ui.notify("No model selected", "error");
				return;
			}

			const goal = args.trim();
			if (!goal) {
				ctx.ui.notify("Usage: /handoff-new-session <goal for new session>", "error");
				return;
			}

			// Gather conversation context from current branch. If the branch was compacted,
			// include the compaction summary plus entries from firstKeptEntryId onward.
			const messages = getHandoffMessages(ctx.sessionManager.getBranch());

			if (messages.length === 0) {
				ctx.ui.notify("No conversation to hand off", "error");
				return;
			}

			// Convert to LLM format and serialize
			const llmMessages = convertToLlm(messages);
			const conversationText = serializeConversation(llmMessages);
			const currentSessionFile = ctx.sessionManager.getSessionFile();

			// Generate the handoff prompt with loader UI
			const result = await ctx.ui.custom<string | null>((tui, theme, _kb, done) => {
				const loader = new BorderedLoader(tui, theme, `Generating handoff prompt...`);
				loader.onAbort = () => done(null);

				const doGenerate = async () => {
					const userMessage: Message = {
						role: "user",
						content: [
							{
								type: "text",
								text: `## Conversation History\n\n${conversationText}\n\n## User's Goal for New Thread\n\n${goal}`,
							},
						],
						timestamp: Date.now(),
					};

					const response = await ctx.modelRegistry.complete(
						ctx.model!,
						{ systemPrompt: SYSTEM_PROMPT, messages: [userMessage] },
						{
							signal: loader.signal,
							cacheRetention: "none",
							sessionId: uuidv7(),
						},
					);

					if (response.stopReason === "aborted") {
						return null;
					}

					return response.content
						.filter((c): c is { type: "text"; text: string } => c.type === "text")
						.map((c) => c.text)
						.join("\n");
				};

				doGenerate()
					.then(done)
					.catch((err) => {
						console.error("Handoff generation failed:", err);
						done(null);
					});

				return loader;
			});

			if (result === null) {
				ctx.ui.notify("Cancelled", "info");
				return;
			}

			// Let user edit the generated prompt
			const editedPrompt = await ctx.ui.editor("Edit handoff prompt", result + parentNote(currentSessionFile));

			if (editedPrompt === undefined) {
				ctx.ui.notify("Cancelled", "info");
				return;
			}

			// Create new session with parent tracking. Use the replacement-session
			// context for post-switch UI work; the original ctx is stale after a
			// successful session replacement.
			const newSessionResult = await ctx.newSession({
				parentSession: currentSessionFile,
				withSession: async (replacementCtx) => {
					replacementCtx.ui.setEditorText(editedPrompt);
					replacementCtx.ui.notify("Handoff ready. Submit when ready.", "info");
				},
			});

			if (newSessionResult.cancelled) {
				ctx.ui.notify("New session cancelled", "info");
			}
		},
	});
}
