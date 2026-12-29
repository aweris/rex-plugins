import { type ChildProcess, execFile, spawn } from "node:child_process";
import { createInterface } from "node:readline";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import type {
	ExtensionAPI,
	ExtensionContext,
} from "@earendil-works/pi-coding-agent";

const run = promisify(execFile);
const link = fileURLToPath(new URL("../../rex-link", import.meta.url));

export default function (pi: ExtensionAPI) {
	const env = process.env;
	const worker = env.REX_LINK_WAKE === "pi";
	if (!worker && (!env.REX_BLOCK || !env.REX_ENDPOINT || env.REX_LINK_HUB))
		return;

	const skill = worker ? "rex-link" : "delegate-in-rex";
	pi.on("resources_discover", () => ({
		skillPaths: [
			fileURLToPath(new URL(`../../skills/${skill}/SKILL.md`, import.meta.url)),
		],
	}));

	let session: string | undefined;
	let watcher: ChildProcess | undefined;
	let participant: string | undefined;

	function listen(ctx: ExtensionContext, id?: string) {
		if (!session || ctx.sessionManager.getSessionId() !== session) return;
		if (watcher && participant === id) return;
		watcher?.kill();
		participant = id;
		const child = spawn(link, ["watch", "pi"], {
			stdio: ["ignore", "pipe", "inherit"],
		});
		watcher = child;
		createInterface({ input: child.stdout }).on("line", (notice) => {
			if (watcher !== child || ctx.sessionManager.getSessionId() !== session)
				return;
			pi.sendMessage(
				{ customType: "rex-link", content: notice, display: true },
				{ triggerTurn: true, deliverAs: "followUp" },
			);
		});
		child.on("error", () => {
			if (watcher === child)
				ctx.ui.notify("Could not start the Link listener", "error");
		});
		child.on("close", (code) => {
			if (watcher !== child) return;
			watcher = undefined;
			if (code === 0) participant = undefined;
			else ctx.ui.notify("Link listener stopped", "warning");
		});
	}

	pi.on("session_start", async ({ reason }, ctx) => {
		const id = ctx.sessionManager.getSessionId();
		// Workers can load this extension both globally and through --extension.
		if (env.REX_LINK_PI_SESSION === id) return;
		if (worker) {
			if (!env.REX_LINK_ID || (reason !== "startup" && reason !== "reload"))
				return;
			await run(link, ["bind", "pi"], {
				env: { ...env, REX_LINK_PI_SESSION: id },
			});
		}
		session = id;
		env.REX_LINK_PI_SESSION = id;
		if (worker || (reason === "reload" && env.REX_LINK_PI_RESUME === id))
			listen(ctx);
		delete env.REX_LINK_PI_RESUME;
	});

	pi.on("tool_result", async (event, ctx) => {
		if (
			!session ||
			worker ||
			event.toolName !== "bash" ||
			!/\battach\b/.test(String(event.input.command))
		)
			return;
		// The shell may capture or reformat attach's output.
		const current = session;
		const { stdout } = await run(link, ["_attached", "pi"]);
		const peer = JSON.parse(stdout);
		if (peer && current === session) listen(ctx, peer.id);
	});

	pi.on("session_shutdown", async ({ reason }) => {
		if (!session) return;
		const current = session;
		session = undefined;
		const active = worker || watcher || participant;
		watcher?.kill();
		watcher = undefined;
		try {
			if (!active) return;
			if (reason === "reload") env.REX_LINK_PI_RESUME = current;
			else await run(link, ["close", "pi"]);
		} finally {
			if (worker && reason !== "reload") delete env.REX_LINK_ID;
			delete env.REX_LINK_PI_SESSION;
		}
	});
}
