"""Fill the runtime URLs from `terraform output -json runtime_urls` (stdin) into a NiFi Hub config."""
import json
import sys
from pathlib import Path

config = Path(sys.argv[1])
urls = json.load(sys.stdin)
text = config.read_text()
for key, url in urls.items():
    text = text.replace(f"https://__{key}_URL__", url)
if "_URL__" in text:
    sys.exit("A runtime URL placeholder was not filled")
config.write_text(text)
print(json.dumps(urls, indent=2))
