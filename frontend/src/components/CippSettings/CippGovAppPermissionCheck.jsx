import { useState } from 'react'
import {
  Alert,
  AlertTitle,
  Box,
  Button,
  Stack,
  Typography,
} from '@mui/material'
import { ApiGetCall } from '../../api/ApiCall'

const formatPermission = (item) => `${item.resource}: ${item.permission}`

const PermissionList = ({ title, items }) =>
  items?.length ? (
    <Box sx={{ mt: 1 }}>
      <Typography variant="subtitle2">{title}</Typography>
      <Typography variant="body2" component="ul" sx={{ m: 0, pl: 3 }}>
        {items.map((item) => (
          <li key={typeof item === 'string' ? item : formatPermission(item)}>
            {typeof item === 'string' ? item : formatPermission(item)}
          </li>
        ))}
      </Typography>
    </Box>
  ) : null

const TenantResult = ({ result }) => {
  const missingCount =
    (result.missingApplication?.length ?? 0) +
    (result.missingDelegated?.length ?? 0) +
    (result.missingRoles?.length ?? 0)
  const name = `${result.tenant} (${result.defaultDomainName})`

  if (result.error) {
    return (
      <Alert severity="error">
        <AlertTitle>{name}</AlertTitle>
        {result.error}
      </Alert>
    )
  }

  return (
    <Alert severity={missingCount ? 'warning' : 'success'}>
      <AlertTitle>
        {missingCount
          ? `${name}: ${missingCount} missing`
          : `${name}: the app has everything CIPP-SAM has`}
      </AlertTitle>
      {missingCount > 0 && (
        <Typography variant="body2">
          Add these to the app registration in portal.azure.us and grant admin
          consent in this tenant again. Assign missing roles to the app under
          Roles and administrators.
        </Typography>
      )}
      <PermissionList
        title="Application permissions"
        items={result.missingApplication}
      />
      <PermissionList
        title="Delegated permissions"
        items={result.missingDelegated?.filter((item) => !item.grantedByCipp)}
      />
      <PermissionList
        title="Delegated permissions CIPP grants itself (run Refresh CPV Permissions on the tenant)"
        items={result.missingDelegated?.filter((item) => item.grantedByCipp)}
      />
      <PermissionList title="Directory roles" items={result.missingRoles} />
      <PermissionList
        title="Not offered in this cloud (nothing to do)"
        items={result.notAvailableInCloud}
      />
    </Alert>
  )
}

export const CippGovAppPermissionCheck = ({ configured }) => {
  const [checkedAt, setCheckedAt] = useState(null)
  const requested = checkedAt !== null
  // A new value per click: Craft caches successful GETs, so a re-check after a fix must not reuse the last answer.
  const check = ApiGetCall({
    url: '/api/ListGovAppPermissions',
    data: { checkedAt },
    queryKey: `GovAppPermissions-${checkedAt}`,
    waiting: requested,
  })
  const results = Array.isArray(check.data) ? check.data : []

  return (
    <Stack spacing={2}>
      <Typography variant="body2">
        CIPP-SAM gains permissions as CIPP adds features. Check that the Azure
        Government app has the same ones in each GCC High and DoD tenant.
      </Typography>
      <Box>
        <Button
          variant="outlined"
          disabled={!configured || check.isFetching}
          onClick={() => setCheckedAt(Date.now())}
        >
          {check.isFetching ? 'Checking...' : 'Check permissions'}
        </Button>
      </Box>
      {check.isError && (
        <Alert severity="error">
          {check.error?.response?.data?.Results ??
            'The permission check failed. Try again.'}
        </Alert>
      )}
      {requested &&
        check.isSuccess &&
        !check.isFetching &&
        results.length === 0 && (
          <Alert severity="info">
            No GCC High or DoD tenants are connected yet.
          </Alert>
        )}
      {!check.isFetching &&
        results.map((result) => (
          <TenantResult key={result.defaultDomainName} result={result} />
        ))}
    </Stack>
  )
}

export default CippGovAppPermissionCheck
