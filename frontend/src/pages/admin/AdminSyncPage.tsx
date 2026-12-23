import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { Info, PlayCircle, RefreshCw } from 'lucide-react';
import { Button, Card, CardBody, CardHeader, Container } from '../../components';
import apiClient from '@/lib/api';

interface SyncStatus {
  status: 'ready' | 'never_run';
  last_sync_at: string | null;
}

interface SyncResult {
  clips_fetched: number;
  clips_created: number;
  clips_updated: number;
  clips_skipped: number;
  errors: string[] | null;
  duration_ms: number;
}

/** The server finishes a sync even if its answer gets lost on the way. */
function lostTheAnswer(error: unknown) {
  const status = (error as { response?: { status?: number } })?.response?.status;
  return status === undefined || (status >= 502 && status <= 504) || (status >= 520 && status <= 524);
}

function Fact({ label, value }: { label: string; value: string }) {
  return (
    <div className="flex items-center justify-between gap-4 py-2 border-b border-border last:border-b-0">
      <span className="text-muted-foreground">{label}</span>
      <span className="font-medium text-right">{value}</span>
    </div>
  );
}

export function AdminSyncPage() {
  const queryClient = useQueryClient();

  const { data: status, isLoading, error } = useQuery<SyncStatus>({
    queryKey: ['sync-status'],
    queryFn: async () => (await apiClient.get('/admin/sync/status')).data,
    refetchInterval: 10000,
  });

  const sync = useMutation<SyncResult>({
    mutationFn: async () => (await apiClient.post('/admin/sync/clips', {})).data,
    onSettled: () => queryClient.invalidateQueries({ queryKey: ['sync-status'] }),
  });

  const lastSync = status?.last_sync_at ? new Date(status.last_sync_at).toLocaleString() : 'Never';

  return (
    <Container className="py-8">
      <div className="mb-6">
        <h1 className="text-3xl font-bold mb-2">Sync Controls</h1>
        <p className="text-muted-foreground">Fetch trending clips from Twitch now</p>
      </div>

      {error && (
        <Card className="mb-6">
          <CardBody>
            <div className="bg-destructive/10 border border-destructive text-destructive px-4 py-3 rounded">
              <p className="font-bold">Error loading sync status</p>
              <p>Unable to connect to sync service. Please try again later.</p>
            </div>
          </CardBody>
        </Card>
      )}

      <Card className="mb-6">
        <CardHeader>
          <h2 className="text-xl font-semibold">Manual Sync</h2>
        </CardHeader>
        <CardBody>
          <div className="flex flex-wrap items-center justify-between gap-4">
            <div>
              <p className="font-medium mb-1">Last sync</p>
              <p className="text-sm text-muted-foreground">{isLoading ? 'Loading' : error ? 'Unknown' : lastSync}</p>
            </div>
            <Button onClick={() => sync.mutate()} disabled={sync.isPending} variant="primary">
              {sync.isPending ? (
                <>
                  <RefreshCw className="w-4 h-4 mr-2 animate-spin" />
                  Syncing
                </>
              ) : (
                <>
                  <PlayCircle className="w-4 h-4 mr-2" />
                  Sync now
                </>
              )}
            </Button>
          </div>

          {sync.isPending && (
            <p className="mt-4 text-sm text-muted-foreground" role="status">
              This can take a few minutes. The sync goes on if you leave this page.
            </p>
          )}

          {sync.isError && (
            <div role="alert" className="mt-4 p-3 bg-red-500/10 border border-red-500/20 text-red-400 rounded text-sm">
              {lostTheAnswer(sync.error)
                ? 'Lost touch with the server. The sync may still be running, so check back in a few minutes.'
                : 'The sync failed. Try again later.'}
            </div>
          )}

          {sync.data && (
            <div className="mt-6 text-sm">
              <h3 className="text-lg font-semibold mb-2">Sync finished</h3>
              <Fact label="Fetched" value={sync.data.clips_fetched.toLocaleString()} />
              <Fact label="Added" value={sync.data.clips_created.toLocaleString()} />
              <Fact label="Updated" value={sync.data.clips_updated.toLocaleString()} />
              <Fact label="Skipped" value={sync.data.clips_skipped.toLocaleString()} />
              <Fact label="Time taken" value={`${(sync.data.duration_ms / 1000).toFixed(1)} seconds`} />
              {sync.data.errors && sync.data.errors.length > 0 && (
                <div className="mt-4">
                  <p className="font-medium mb-1">Errors</p>
                  <ul className="list-disc pl-5 text-muted-foreground">
                    {sync.data.errors.slice(0, 10).map((message, index) => (
                      <li key={index}>{message}</li>
                    ))}
                  </ul>
                </div>
              )}
            </div>
          )}

          <div className="mt-6 p-3 bg-blue-500/10 border border-blue-500/20 text-blue-400 rounded text-sm">
            <p className="font-medium mb-1 flex items-center gap-1.5"><Info size={16} strokeWidth={1.75} /> Note</p>
            <p>clpr also syncs by itself on a schedule. Use this to fetch clips right away.</p>
          </div>
        </CardBody>
      </Card>
    </Container>
  );
}
