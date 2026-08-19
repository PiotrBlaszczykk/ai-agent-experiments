import assert from 'node:assert/strict'
import test from 'node:test'

import { createTodo, updateTodo } from '../src/api.js'


test('createTodo posts the title expected by the backend', async () => {
  const originalFetch = globalThis.fetch
  let request
  globalThis.fetch = async (path, options) => {
    request = { path, options }
    return new Response(
      JSON.stringify({ id: 1, title: 'Read the report', completed: false }),
      { status: 201, headers: { 'Content-Type': 'application/json' } },
    )
  }

  try {
    await createTodo('Read the report')
  } finally {
    globalThis.fetch = originalFetch
  }

  assert.equal(request.path, '/api/todos')
  assert.equal(request.options.method, 'POST')
  assert.deepEqual(JSON.parse(request.options.body), { title: 'Read the report' })
})


test('updateTodo sends the completed state to the backend', async () => {
  const originalFetch = globalThis.fetch
  let request
  globalThis.fetch = async (path, options) => {
    request = { path, options }
    return new Response(
      JSON.stringify({ id: 7, title: 'Ship baseline', completed: true }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    )
  }

  try {
    const updated = await updateTodo(7, { completed: true })
    assert.equal(updated.completed, true)
  } finally {
    globalThis.fetch = originalFetch
  }

  assert.equal(request.path, '/api/todos/7')
  assert.equal(request.options.method, 'PATCH')
  assert.deepEqual(JSON.parse(request.options.body), { completed: true })
})
