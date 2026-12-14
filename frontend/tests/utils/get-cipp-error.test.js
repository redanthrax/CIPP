import { describe, it, expect } from 'vitest'
import { getCippError } from '../../src/utils/get-cipp-error'

const failed = (data) => ({
  message: 'Request failed with status code 400',
  response: { data },
})

describe('getCippError', () => {
  it('reads the message from a standard error response', () => {
    expect(
      getCippError(
        failed({ Results: [{ resultText: 'UPN is required', state: 'error' }] })
      )
    ).toBe('UPN is required')
  })

  it('joins several messages', () => {
    const body = {
      Results: [
        { resultText: 'UPN is required', state: 'error' },
        { resultText: 'Tenant not found', state: 'error' },
      ],
    }
    expect(getCippError(failed(body))).toBe('UPN is required, Tenant not found')
  })

  it('still reads the older shapes', () => {
    expect(getCippError(failed('Endpoint not found'))).toBe(
      'Endpoint not found'
    )
    expect(getCippError(failed({ error: "Endpoint 'X' not found" }))).toBe(
      "Endpoint 'X' not found"
    )
  })
})
