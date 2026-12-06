// OpenCode adapter: one slash command per wrapper in skills/, plus the sail-guard bridge.
// Behavior lives in commands/ and agents/; nothing here duplicates it.
import { spawnSync } from "node:child_process"
import { readFileSync, readdirSync } from "node:fs"
import { dirname, join } from "node:path"
import { fileURLToPath } from "node:url"
import { Plugin } from "@opencode/plugin"

const root = dirname(dirname(fileURLToPath(import.meta.url)))
const guard = join(root, "scripts", "sail-guard.sh")

function wrappers() {
  const dir = join(root, "skills")
  return readdirSync(dir, { withFileTypes: true })
    .filter((entry) => entry.isDirectory())
    .map((entry) => {
      const path = join(dir, entry.name, "SKILL.md")
      const [, frontmatter = "", body = ""] = readFileSync(path, "utf8").match(/^---\n([\s\S]*?)\n---\n([\s\S]*)$/) ?? []
      const description = frontmatter.match(/^description:\s*(.+)$/m)?.[1] ?? ""
      return { name: entry.name, path, description, body }
    })
}

export default Plugin.define({
  id: "bc-harness",
  async setup(ctx) {
    // Commands, not skills: a skill hidden from the model loads only when the model
    // chooses to call the skill tool, and a typed @id did not make it (OpenCode 2.4.5).
    await ctx.command.transform((editor) => {
      for (const wrapper of wrappers()) {
        editor.add({
          name: wrapper.name,
          description: wrapper.description,
          execute: async ({ sessionID, prompt, delivery }) => {
            await ctx.session.prompt({
              ...prompt,
              sessionID,
              // The wrapper resolves the plugin root from the location of its SKILL.md.
              text: `This SKILL.md is at ${wrapper.path}\n\n${wrapper.body}\n\nText accompanying this invocation:\n${prompt.text}`,
              delivery,
            })
          },
        })
      }
    })

    await ctx.tool.hook("execute.before", (event) => {
      if (event.tool !== "shell") return
      const input = event.input as { command?: string }
      if (!input.command) return
      // sail-guard's Claude contract: hook JSON on stdin, exit 2 blocks, stderr goes to the agent.
      const result = spawnSync(guard, {
        input: JSON.stringify({ cwd: ctx.location.directory, tool_input: { command: input.command } }),
        encoding: "utf8",
      })
      if (result.status === 2) throw new Error(result.stderr)
    })
  },
})
