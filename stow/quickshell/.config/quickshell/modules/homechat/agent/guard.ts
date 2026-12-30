// Safety net for the Home Assistant chat, enforced in code (not by the prompt):
//  1. Only Home Assistant tools run, whatever else might get registered.
//  2. Reading and plain device control run directly. Everything else (building,
//     changing config, deleting, locks, alarm, restart) needs a click.
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const PREFIX = "mcp__homeassistant__";

const READ = /^ha_(search|search_tools|get_\w+|config_get_\w+|config_list_\w+|call_read_tool)$/;
// ha_call_write_tool targets that only operate devices
const CONTROL = new Set(["ha_call_service", "ha_bulk_control"]);
const SENSITIVE = /\b(lock|alarm_control_panel|hassio|backup|update|shell_command|homeassistant\.?(restart|stop))\b/;

type Args = Record<string, any>;

function parse(value: unknown): Args {
	if (typeof value !== "string") return (value ?? {}) as Args;
	try {
		return JSON.parse(value);
	} catch {
		return {};
	}
}

function needsConfirm(tool: string, input: Args): boolean {
	if (READ.test(tool)) return false;
	if (tool === "ha_manage_backup") return !["list", "view", "diff"].includes(input.action);
	if (tool === "ha_call_write_tool" && CONTROL.has(input.name)) {
		const args = parse(input.arguments);
		if (Object.keys(args).length === 0) return true; // unreadable → ask
		if (args.domain === "homeassistant" && /^(restart|stop)/.test(args.service ?? "")) return true;
		return SENSITIVE.test(JSON.stringify(args));
	}
	return true; // unknown tools too
}

export default function (pi: ExtensionAPI) {
	pi.on("tool_call", async (event, ctx) => {
		if (!event.toolName.startsWith(PREFIX))
			return { block: true, reason: "Only Home Assistant tools are allowed here." };

		const tool = event.toolName.slice(PREFIX.length);
		const input = event.input as Args;
		if (!needsConfirm(tool, input)) return;

		const proxied = /^ha_call_\w+_tool$/.test(tool);
		const name = String(proxied ? input.name : tool).replace(/^ha_/, "").replace(/_/g, " ");
		const details = JSON.stringify(proxied ? parse(input.arguments) : input, null, 2);
		const ok = await ctx.ui.confirm(name, details);
		if (!ok) return { block: true, reason: "The user declined this change." };
	});
}
