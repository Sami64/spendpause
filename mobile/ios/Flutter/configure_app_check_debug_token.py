import json
import os
import re
from pathlib import Path


resources = Path(os.environ["TARGET_BUILD_DIR"]) / os.environ["UNLOCALIZED_RESOURCES_FOLDER_PATH"]
output = resources / "SpendPauseAppCheckDebugToken.txt"
output.unlink(missing_ok=True)

if os.environ["CONFIGURATION"] == "Debug":
    config = Path(os.environ["SRCROOT"]) / "../../firebase/debug-tokens.local.json"
    if config.is_file():
        try:
            values = json.loads(config.read_text(encoding="utf-8"))
        except (ValueError, OSError):
            raise SystemExit("error: Invalid firebase/debug-tokens.local.json") from None
        if not isinstance(values, dict):
            raise SystemExit("error: Expected a JSON object in firebase/debug-tokens.local.json")
        token = values.get("iosDebugToken", "")
        if not isinstance(token, str):
            raise SystemExit("error: iosDebugToken must be a UUID or an empty string")
        token = token.strip()
        if token:
            if not re.fullmatch(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", token):
                raise SystemExit("error: iosDebugToken must be a UUID or an empty string")
            resources.mkdir(parents=True, exist_ok=True)
            output.write_text(token, encoding="utf-8")
