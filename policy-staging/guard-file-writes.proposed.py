"""guard-file-writes: managed PreToolUse hook for Claude Code file tools.

Dec 3, 2026 change (authorized by Eddie): besides the launch folder, the session scratchpad and
the memory folder, file tools may also write inside the project folders listed in the managed
policy's permissions.additionalDirectories (read from the root-owned managed-settings.json, so
the two lists can't drift apart). Each such folder must be absolute, exist, and not be /,
/Users or the home folder itself. Everything else is unchanged.
"""
import json
import os
import re
import stat
import sys

PATH_FIELD = {"Write": "file_path", "Edit": "file_path", "MultiEdit": "file_path", "NotebookEdit": "notebook_path"}
MANAGED_SETTINGS = "/Library/Application Support/ClaudeCode/managed-settings.json"


def deny(msg):
    sys.stderr.write("Blocked by managed policy (guard-file-writes): " + msg + "\n")
    sys.exit(2)


def inside(path, root):
    return path == root or path.startswith(root + "/")


def too_broad(path, home_real):
    return path in ("/", "/Users", home_real) or not os.path.isdir(path)


def managed_project_dirs(home_real):
    """The additionalDirectories of the managed policy, resolved; unusable entries are skipped."""
    try:
        with open(MANAGED_SETTINGS) as f:
            dirs = json.load(f).get("permissions", {}).get("additionalDirectories", [])
    except Exception:
        return []
    out = []
    if isinstance(dirs, list):
        for d in dirs:
            if isinstance(d, str) and d.startswith("/") and "\x00" not in d:
                r = os.path.realpath(d)
                if not too_broad(r, home_real):
                    out.append(r)
    return out


def main():
    try:
        data = json.loads(sys.stdin.read())
    except Exception as e:
        deny("could not read the hook input (%s)" % type(e).__name__)
    if not isinstance(data, dict):
        deny("the hook input is not a JSON object")

    tool = data.get("tool_name")
    field = PATH_FIELD.get(tool)
    if field is None:
        deny("unexpected tool %r" % (tool,))
    tool_input = data.get("tool_input")
    if not isinstance(tool_input, dict):
        deny("tool_input is missing")
    target = tool_input.get(field)
    if not isinstance(target, str) or not target or "\x00" in target:
        deny("%s is missing or invalid" % field)
    if not target.startswith("/"):
        deny("the path must be absolute: %r" % target)

    project = os.environ.get("CLAUDE_PROJECT_DIR", "")
    if not project.startswith("/"):
        deny("CLAUDE_PROJECT_DIR is not set to an absolute path")
    project_real = os.path.realpath(project)
    home_real = os.path.realpath(os.path.expanduser("~"))
    if too_broad(project_real, home_real):
        deny("the launch folder %r is too broad or does not exist" % project_real)

    slug = re.sub(r"[^A-Za-z0-9]", "-", project)
    roots = [project_real]
    session_id = data.get("session_id")
    if isinstance(session_id, str) and re.fullmatch(r"[A-Za-z0-9-]{8,64}", session_id):
        roots.append(os.path.realpath("/private/tmp/claude-%d/%s/%s" % (os.getuid(), slug, session_id)))
    roots.append(os.path.realpath(os.path.join(home_real, ".claude", "projects", slug, "memory")))
    roots.extend(managed_project_dirs(home_real))

    resolved = os.path.realpath(target)
    if not any(inside(resolved, root) for root in roots):
        deny("%s resolves to %s, which is outside the launch folder %s and the policy's project folders" % (target, resolved, project_real))

    try:
        st = os.lstat(resolved)
    except FileNotFoundError:
        return
    if stat.S_ISREG(st.st_mode) and st.st_nlink > 1:
        deny("%s has %d hard links; refusing to write through a link" % (resolved, st.st_nlink))
    if not stat.S_ISREG(st.st_mode):
        deny("%s is not a regular file" % resolved)


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except BaseException as e:
        deny("internal error (%s)" % type(e).__name__)
