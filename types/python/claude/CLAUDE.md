## This box: Python

Python 3 with venv, pip and the headers for building extensions (gcc), plus
uv and uvx. The system Python is read-only: make a virtual environment in the
project (`uv venv`, `python3 -m venv`), or `uv tool install` into ~/.local/bin,
which is on your PATH and kept. Packages come from pypi.org.
