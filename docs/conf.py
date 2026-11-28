"""Sphinx configuration for the Steady docs (https://h-bombmxpwr.github.io/steady/).

The pages are Markdown, read through MyST. Build locally with:

    python3 -m venv .venv && .venv/bin/pip install -r docs/requirements.txt
    .venv/bin/sphinx-build -W -b html docs docs/_build/html

and open docs/_build/html/index.html. GitHub Actions
(.github/workflows/docs.yml) builds and publishes on every push to main.
"""

project = "Steady"
author = "Steady"
copyright = "2026, Steady"

extensions = [
    "myst_parser",
    "sphinx.ext.githubpages",   # writes .nojekyll so Pages serves _static as-is
]

source_suffix = {".md": "markdown"}
root_doc = "index"
exclude_patterns = ["_build", "_themes", "README.md", ".DS_Store"]

# MyST: heading anchors so links like page.md#section resolve, and
# attribute blocks for the `{.lede}` intro and `{.next}` footer paragraphs.
myst_heading_anchors = 3
myst_enable_extensions = ["attrs_block", "colon_fence", "deflist"]

# A small in-repo theme (docs/_themes/steady) carrying the design the site
# had under Jekyll.
html_theme = "steady"
html_theme_path = ["_themes"]
html_title = "Steady"
html_short_title = "Steady"
html_baseurl = "https://h-bombmxpwr.github.io/steady/"
html_show_sourcelink = False
html_copy_source = False
html_use_index = False
html_permalinks_icon = "#"
