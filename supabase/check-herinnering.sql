-- Nakijken of de geplande taken (pg_cron) lopen. Plak in de Supabase SQL Editor en klik Run (verandert niets).
-- Per taak: hoe vaak ze liep, wanneer het laatst, en het laatste resultaat.
-- falcone-weekdoel-herinnering zonder runs = ze is nog nooit afgegaan sinds ze ingepland werd.
-- Lopen de andere taken (bv. falcone-overzicht, elke minuut) wel, dan werkt pg_cron.
-- "succeeded" wil enkel zeggen dat de taak liep, niet dat Discord het bericht aanvaardde.
-- Na update-weekdoel-herstel.sql zie je per week of de herinnering verstuurd is met: select * from weekdoel_herinneringen order by week desc
select j.jobname, j.schedule, j.active,
       count(d.runid) as runs,
       max(d.start_time) at time zone 'Europe/Brussels' as laatst_brussel,
       (array_agg(d.status order by d.start_time desc))[1] as laatste_status,
       (array_agg(d.return_message order by d.start_time desc))[1] as laatste_melding
from cron.job j
left join cron.job_run_details d on d.jobid = j.jobid
where j.jobname like 'falcone-%'
group by j.jobid, j.jobname, j.schedule, j.active
order by j.jobname;
