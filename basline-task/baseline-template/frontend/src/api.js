async function request(path, options = {}) {
  const response = await fetch(path, {
    headers: { 'Content-Type': 'application/json' },
    ...options,
  })
  if (!response.ok) {
    throw new Error(`Todo API request failed: ${response.status}`)
  }
  if (response.status === 204) {
    return null
  }
  return response.json()
}

export function listTodos() {
  return request('/api/todos')
}

export function createTodo(title) {
  return request('/api/todos', {
    method: 'POST',
    body: JSON.stringify({ title }),
  })
}

export function updateTodo(id, changes) {
  return request(`/api/todos/${id}`, {
    method: 'PATCH',
    body: JSON.stringify(changes),
  })
}
