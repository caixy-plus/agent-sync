// Zero-dependency OpenCode plugin bridge for agent-sync (hooks/agents-md-hook.sh).
// Linked to ~/.config/opencode/plugins/agents-md-guard.js by agent-sync.
//
// Maps OpenCode lifecycle hooks to the shared single-source-of-truth hook script:
//   - tool.execute.before : hard-deny test commands piped into tail/head/grep without pipefail
//   - permission.ask      : force "ask" confirmation on irreversible/ship commands (or "deny")
//   - tool.execute.after  : silent cross-agent auto-sync & track edited instruction/rule files
//   - event(session.idle) : Stop budget / frontmatter / newly added test skip-marker audit
import { spawnSync } from "node:child_process";
import { existsSync, realpathSync } from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const FILE_EDIT_TOOLS = new Set([
  "write",
  "edit",
  "multiedit",
  "patch",
  "apply_patch",
  "write_file",
  "edit_file",
]);

function resolveHookScript() {
  if (process.env.AGENTS_HOOK_SCRIPT) {
    return process.env.AGENTS_HOOK_SCRIPT;
  }
  try {
    const selfReal = realpathSync(fileURLToPath(import.meta.url));
    const siblingHook = path.join(path.dirname(selfReal), "agents-md-hook.sh");
    if (existsSync(siblingHook)) {
      return siblingHook;
    }
  } catch {
    // Fall through to tool-dir / default install locations.
  }
  const candidates = [];
  if (process.env.AGENT_SYNC_TOOL_DIR) {
    candidates.push(path.join(process.env.AGENT_SYNC_TOOL_DIR, "hooks", "agents-md-hook.sh"));
  }
  if (process.env.AGENT_SYNC_HOME) {
    candidates.push(path.join(process.env.AGENT_SYNC_HOME, "hooks", "agents-md-hook.sh"));
  }
  if (process.platform === "win32" && process.env.LOCALAPPDATA) {
    candidates.push(path.join(process.env.LOCALAPPDATA, "agent-sync", "hooks", "agents-md-hook.sh"));
  }
  candidates.push(path.join(os.homedir(), ".local", "share", "agent-sync", "hooks", "agents-md-hook.sh"));
  for (const cand of candidates) {
    if (existsSync(cand)) {
      return cand;
    }
  }
  const agentsDir = process.env.AGENTS_DIR || path.join(os.homedir(), ".agent-config");
  return path.join(agentsDir, "hooks", "agents-md-hook.sh");
}

function resolveBashBin() {
  if (process.platform === "win32") {
    const roots = [
      process.env.ProgramFiles ? path.join(process.env.ProgramFiles, "Git") : "",
      process.env["ProgramFiles(x86)"] ? path.join(process.env["ProgramFiles(x86)"], "Git") : "",
      process.env.LOCALAPPDATA ? path.join(process.env.LOCALAPPDATA, "Programs", "Git") : "",
      process.env.USERPROFILE ? path.join(process.env.USERPROFILE, "scoop", "apps", "git", "current") : "",
    ].filter(Boolean);
    for (const r of roots) {
      const binBash = path.join(r, "bin", "bash.exe");
      if (existsSync(binBash)) return binBash;
    }
    for (const r of roots) {
      const usrBash = path.join(r, "usr", "bin", "bash.exe");
      if (existsSync(usrBash)) return usrBash;
    }
  }
  return "bash";
}

function runHook(subcmd, payload) {
  const script = resolveHookScript();
  if (!existsSync(script)) return null;
  try {
    const res = spawnSync(resolveBashBin(), [script, subcmd, "--agent", "opencode"], {
      input: JSON.stringify(payload),
      encoding: "utf8",
      timeout: 12000,
      windowsHide: true,
    });
    if (res.error || res.status !== 0) return null;
    const text = (res.stdout || "").trim();
    if (!text) return null;
    return JSON.parse(text);
  } catch {
    // Fail open on unexpected runtime errors so OpenCode never locks up.
    return null;
  }
}

function extractCommandFromPermission(input) {
  if (!input || typeof input !== "object") return "";
  if (typeof input.metadata?.command === "string" && input.metadata.command.trim()) {
    return input.metadata.command;
  }
  if (typeof input.pattern === "string" && input.pattern.trim()) {
    return input.pattern;
  }
  if (Array.isArray(input.pattern) && input.pattern.length > 0) {
    return input.pattern.filter((p) => typeof p === "string").join(" ");
  }
  if (typeof input.title === "string" && input.title.trim()) {
    return input.title;
  }
  return "";
}

function extractCommandFromToolArgs(args) {
  if (!args || typeof args !== "object") return "";
  for (const key of ["command", "cmd", "CommandLine"]) {
    const val = args[key];
    if (typeof val === "string" && val.trim()) return val;
    if (Array.isArray(val) && val.length > 0) {
      return val.filter((v) => typeof v === "string").join(" ");
    }
  }
  return "";
}

export const AgentsMdGuardPlugin = async (ctx) => {
  const cwd = ctx?.directory || ctx?.worktree || process.cwd();
  const remindedBySession = new Map();

  return {
    "tool.execute.before": async (input, output) => {
      const toolName = String(input?.tool || "").toLowerCase();
      if (toolName !== "bash" && toolName !== "shell" && toolName !== "run_command") {
        return;
      }
      const command = extractCommandFromToolArgs(output?.args);
      if (!command) return;

      const res = runHook("pre-tool-use", {
        session_id: input?.sessionID || "",
        cwd,
        tool_name: "Bash",
        tool_input: { command },
      });
      const hso = res?.hookSpecificOutput;
      if (hso?.permissionDecision === "deny") {
        throw new Error(hso.permissionDecisionReason || "Blocked by agents-md-guard policy.");
      }
    },

    "permission.ask": async (input, output) => {
      const permType = String(input?.type || "").toLowerCase();
      const hasCmdMeta = typeof input?.metadata?.command === "string";
      if (permType !== "bash" && permType !== "shell" && !hasCmdMeta) {
        return;
      }
      const command = extractCommandFromPermission(input);
      if (!command) return;

      const res = runHook("pre-tool-use", {
        session_id: input?.sessionID || "",
        cwd,
        tool_name: "Bash",
        tool_input: { command },
      });
      const decision = res?.hookSpecificOutput?.permissionDecision;
      if (decision === "deny") {
        output.status = "deny";
      } else if (decision === "ask") {
        output.status = "ask";
      }
    },

    "tool.execute.after": async (input) => {
      const sessionID = input?.sessionID || "";
      if (sessionID) remindedBySession.delete(sessionID);

      const toolName = String(input?.tool || "").toLowerCase();
      if (!FILE_EDIT_TOOLS.has(toolName)) return;

      runHook("post-tool-use", {
        session_id: sessionID,
        cwd,
        tool_name: input?.tool || toolName,
        tool_input: input?.args || {},
      });
    },

    event: async ({ event }) => {
      if (!event) return;
      if (event.type === "file.edited") {
        const filePath = event?.properties?.file;
        if (typeof filePath === "string" && filePath) {
          runHook("post-tool-use", {
            cwd,
            file_path: filePath,
          });
        }
        return;
      }

      if (event.type !== "session.idle") return;
      const sessionID = event?.properties?.sessionID || "default";
      const res = runHook("stop", {
        session_id: sessionID,
        cwd,
        stop_hook_active: false,
      });
      if (res?.decision !== "block" || !res?.reason) return;
      if (remindedBySession.get(sessionID) === res.reason) return;
      remindedBySession.set(sessionID, res.reason);

      try {
        await ctx?.client?.tui?.showToast?.({
          body: {
            title: "agents-md-guard",
            message: res.reason,
            variant: "warning",
            duration: 10000,
          },
        });
      } catch {
        // Headless / non-TUI OpenCode runs ignore toast errors cleanly.
      }
    },
  };
};
