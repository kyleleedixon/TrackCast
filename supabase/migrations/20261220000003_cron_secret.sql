-- The refresh job authenticates with a dedicated secret ('cron_secret' in the
-- vault, CRON_SECRET in the function's secrets) instead of the service key.
do $$
begin
  perform cron.unschedule('refresh-forecasts') where exists (select 1 from cron.job where jobname = 'refresh-forecasts');
  perform cron.schedule('refresh-forecasts', '*/15 * * * *', $job$
    select net.http_post(
      url     := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url') || '/functions/v1/refresh-forecasts',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'cron_secret')),
      body    := '{}'::jsonb,
      timeout_milliseconds := 150000);
  $job$);
end $$;

-- The service key is no longer needed in the vault.
delete from vault.secrets where name = 'service_role_key';
