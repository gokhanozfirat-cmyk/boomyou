-- Archive read messages every 5 minutes instead of every minute (Disk IO).
select cron.alter_job(
  (select jobid from cron.job where jobname = 'archive_due_read_messages_every_minute'),
  schedule := '*/5 * * * *');

-- Keep pg_cron's run log to one day so it never grows unbounded again.
-- (One-time cleanup on 2026-12-20 removed 302,338 old run rows.)
select cron.schedule(
  'purge_cron_run_details_daily',
  '17 3 * * *',
  $$delete from cron.job_run_details where end_time < now() - interval '1 day'$$);
