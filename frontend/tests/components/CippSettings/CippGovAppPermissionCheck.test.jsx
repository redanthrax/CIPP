import React from 'react'
import { screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithTheme } from '../../test-utils'
import { CippGovAppPermissionCheck } from '../../../src/components/CippSettings/CippGovAppPermissionCheck'
import { ApiGetCall } from '../../../src/api/ApiCall'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
import { api, getResult } from '../../mocks/api-call'

const rows = [
  {
    tenant: 'Gov',
    defaultDomainName: 'gov.us',
    missingApplication: [
      { resource: 'Microsoft Graph', permission: 'Group.Read.All' },
    ],
    missingDelegated: [
      {
        resource: 'Microsoft Graph',
        permission: 'Mail.Read',
        grantedByCipp: false,
      },
      {
        resource: 'Office 365 Reports',
        permission: 'user_impersonation',
        grantedByCipp: true,
      },
    ],
    missingRoles: ['Compliance Administrator'],
    notAvailableInCloud: [
      {
        resource: 'Microsoft Graph',
        permission: 'NotInGov.Read',
        type: 'Application',
      },
    ],
    resourcesNotInTenant: [],
    error: null,
  },
  {
    tenant: 'Clean',
    defaultDomainName: 'clean.us',
    missingApplication: [],
    missingDelegated: [],
    missingRoles: [],
    notAvailableInCloud: [],
    resourcesNotInTenant: [],
    error: null,
  },
  {
    tenant: 'Broken',
    defaultDomainName: 'broken.us',
    error: 'Could not check this tenant: denied',
  },
]

describe('CippGovAppPermissionCheck', () => {
  it('does not call the check until asked', async () => {
    api.get = getResult({ data: rows })
    renderWithTheme(<CippGovAppPermissionCheck configured />)
    expect(ApiGetCall).toHaveBeenLastCalledWith(
      expect.objectContaining({ waiting: false })
    )
    await userEvent.click(
      screen.getByRole('button', { name: 'Check permissions' })
    )
    const first = ApiGetCall.mock.lastCall[0]
    expect(first).toEqual(
      expect.objectContaining({
        url: '/api/ListGovAppPermissions',
        waiting: true,
      })
    )
    await new Promise((resolve) => setTimeout(resolve, 5))
    await userEvent.click(
      screen.getByRole('button', { name: 'Check permissions' })
    )
    expect(ApiGetCall.mock.lastCall[0].queryKey).not.toBe(first.queryKey)
    expect(ApiGetCall.mock.lastCall[0].data.checkedAt).not.toBe(
      first.data.checkedAt
    )
  })

  it('lists what each tenant is missing and separates what the cloud does not offer', () => {
    api.get = getResult({ data: rows })
    renderWithTheme(<CippGovAppPermissionCheck configured />)
    expect(screen.getByText('Gov (gov.us): 4 missing')).toBeInTheDocument()
    expect(
      screen.getByText('Microsoft Graph: Group.Read.All')
    ).toBeInTheDocument()
    expect(screen.getByText('Microsoft Graph: Mail.Read')).toBeInTheDocument()
    expect(screen.getByText(/CIPP grants itself/)).toBeInTheDocument()
    expect(screen.getByText('Compliance Administrator')).toBeInTheDocument()
    expect(
      screen.getByText('Microsoft Graph: NotInGov.Read')
    ).toBeInTheDocument()
    expect(
      screen.getByText('Clean (clean.us): the app has everything CIPP-SAM has')
    ).toBeInTheDocument()
    expect(
      screen.getByText('Could not check this tenant: denied')
    ).toBeInTheDocument()
  })

  it('is disabled until the app is configured', () => {
    api.get = getResult({ data: undefined })
    renderWithTheme(<CippGovAppPermissionCheck configured={false} />)
    expect(
      screen.getByRole('button', { name: 'Check permissions' })
    ).toBeDisabled()
  })
})
