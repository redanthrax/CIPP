import React from 'react'
import { act, renderHook, waitFor } from '@testing-library/react'
import { Provider } from 'react-redux'
import { configureStore } from '@reduxjs/toolkit'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { beforeEach, describe, it, expect, vi } from 'vitest'

vi.mock('axios', () => {
  const isAxiosError = (e) => Boolean(e && e.isAxiosError)
  return {
    default: {
      get: vi.fn(),
      post: vi.fn(),
      isAxiosError,
      interceptors: { request: { use: vi.fn() } },
    },
    isAxiosError,
  }
})

import axios from 'axios'
import {
  ApiGetCall,
  ApiGetCallWithPagination,
  ApiPostCall,
} from '../../src/api/ApiCall'

const wrapper = ({ children }) => {
  const store = configureStore({
    reducer: { toasts: (s = { toasts: [] }) => s },
  })
  return (
    <Provider store={store}>
      <QueryClientProvider client={new QueryClient()}>
        {children}
      </QueryClientProvider>
    </Provider>
  )
}

let keyCounter = 0
const uniqueKey = () => `envelope-test-${keyCounter++}`

beforeEach(() => {
  axios.get.mockReset()
  axios.post.mockReset()
  axios.get.mockResolvedValue({ data: { Results: [] } })
  axios.post.mockResolvedValue({ data: { Results: [] } })
  vi.stubGlobal(
    'fetch',
    vi.fn(async () => ({ ok: true, json: async () => ({ version: 'test' }) }))
  )
})

const lastGet = async (hook) => {
  renderHook(hook, { wrapper })
  await waitFor(() => expect(axios.get).toHaveBeenCalled())
  return axios.get.mock.calls[0][1]
}

describe('ApiCall standard response format option', () => {
  it.each([
    [
      'ApiGetCall',
      (envelope) => () =>
        ApiGetCall({ url: '/api/ListUsers', queryKey: uniqueKey(), envelope }),
    ],
    [
      'ApiGetCallWithPagination',
      (envelope) => () =>
        ApiGetCallWithPagination({
          url: '/api/ListUsers',
          queryKey: uniqueKey(),
          envelope,
        }),
    ],
  ])(
    '%s sends the header and the cache parameter only when asked',
    async (_, hook) => {
      const plain = await lastGet(hook(undefined))
      expect(plain.headers['X-CIPP-Envelope']).toBeUndefined()
      expect(plain.params._env).toBeUndefined()

      axios.get.mockClear()
      const opted = await lastGet(hook(true))
      expect(opted.headers['X-CIPP-Envelope']).toBe('1')
      expect(opted.params._env).toBe('1')
    }
  )

  it('ApiPostCall sends the header only when asked', async () => {
    const send = async (envelope) => {
      axios.post.mockClear()
      const { result } = renderHook(() => ApiPostCall({ envelope }), {
        wrapper,
      })
      await act(async () => {
        await result.current.mutateAsync({
          url: '/api/ExecThing',
          data: { id: '1' },
        })
      })
      return axios.post.mock.calls[0][2].headers
    }

    expect((await send(undefined))['X-CIPP-Envelope']).toBeUndefined()
    expect((await send(true))['X-CIPP-Envelope']).toBe('1')
  })

  describe('ApiPostCall picker values', () => {
    const sent = async (envelope, data, bulkRequest = false) => {
      axios.post.mockClear()
      const { result } = renderHook(() => ApiPostCall({ envelope }), {
        wrapper,
      })
      await act(async () => {
        await result.current.mutateAsync({
          url: '/api/ExecThing',
          data,
          bulkRequest,
        })
      })
      return axios.post.mock.calls.map((call) => call[1])
    }
    const form = {
      user: { label: 'Adele Vance', value: 'adele@contoso.com' },
      groups: [
        { label: 'Sales', value: 'g1' },
        { label: 'IT', value: 'g2' },
      ],
      template: { settings: { mode: { label: 'On', value: 'on' } } },
      note: 'hello',
    }

    it('sends picker fields as plain values when asked', async () => {
      const [body] = await sent(true, form)
      expect(body.user).toBe('adele@contoso.com')
      expect(body.groups).toEqual(['g1', 'g2'])
      expect(body.template).toEqual(form.template)
      expect(body.note).toBe('hello')
    })

    it('sends the form unchanged when not asked', async () => {
      const [body] = await sent(undefined, form)
      expect(body).toEqual(form)
    })

    it('flattens each row of a bulk request', async () => {
      const bodies = await sent(
        true,
        [
          { user: { label: 'A', value: 'a' } },
          { user: { label: 'B', value: 'b' } },
        ],
        true
      )
      expect(bodies).toEqual([{ user: 'a' }, { user: 'b' }])
    })
  })
})
