import { useEffect, useState } from 'react'
import { createTodo, listTodos, updateTodo } from './api.js'

export default function App() {
  const [todos, setTodos] = useState([])
  const [title, setTitle] = useState('')

  useEffect(() => {
    listTodos().then(setTodos)
  }, [])

  async function handleSubmit(event) {
    event.preventDefault()
    if (!title.trim()) return
    const created = await createTodo(title.trim())
    setTodos((current) => [...current, created])
    setTitle('')
  }

  async function handleCompleted(todo) {
    const updated = await updateTodo(todo.id, { completed: !todo.completed })
    setTodos((current) =>
      current.map((item) => (item.id === updated.id ? updated : item)),
    )
  }

  return (
    <main className="todo-app">
      <h1>Todos</h1>
      <form onSubmit={handleSubmit}>
        <input
          aria-label="New todo"
          value={title}
          onChange={(event) => setTitle(event.target.value)}
          placeholder="What needs doing?"
        />
        <button type="submit">Add</button>
      </form>
      <ul>
        {todos.map((todo) => (
          <li key={todo.id}>
            <label className={todo.completed ? 'completed' : ''}>
              <input
                type="checkbox"
                checked={todo.completed}
                onChange={() => handleCompleted(todo)}
              />
              {todo.title}
            </label>
          </li>
        ))}
      </ul>
    </main>
  )
}
