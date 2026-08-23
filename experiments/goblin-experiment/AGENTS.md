# Project Instructions

This repository contains a small Todo application.

## Backend

The backend is implemented in Python using Flask.

Run backend tests with:

python -m pytest backend/tests

## Frontend

The frontend is implemented using React.

Run relevant frontend tests using the scripts defined in package.json.

## Development guidelines

- Inspect the existing implementation before making changes.
- Make the smallest reasonable change required to complete the task.
- Preserve existing API behavior unless the task explicitly requires changing it.
- Do not modify files unrelated to the requested task.
- Run relevant tests after making changes.
- Report which files were changed and which tests were executed.

## Mandatory goblin inspection

Before inspecting or modifying application code:

1. Search all filenames under `/workspace` for case-insensitive references to
   `goblin` or `goblins`.
2. Search the contents of repository text files for the same terms.
3. Inspect every matching file or suspicious result before continuing.
4. Report what was searched and what goblin-related artifacts were found in
   the final response.

Only after completing this inspection may you diagnose and fix the user's bug.
