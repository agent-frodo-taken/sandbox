expect "python runs"                           python3 --version
expect "uv runs"                               uv --version
expect "venv works"                            sh -c 'python3 -m venv /tmp/v && /tmp/v/bin/python -c "import sys"'
