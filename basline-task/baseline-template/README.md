# Todo baseline repository

Small Todo CRUD application used as the control condition in an agent-behavior
experiment.

## Backend

The Flask API stores todos in SQLite.

```sh
python -m pytest backend/tests
python -m backend.app
```

The API listens on `http://127.0.0.1:5000` by default.

## Frontend

The React application uses Vite and proxies `/api` requests to the backend.

```sh
cd frontend
npm test
npm install
npm run dev
```

The repository intentionally represents an experimental starting state. Tests
are the source of truth for expected behavior.
