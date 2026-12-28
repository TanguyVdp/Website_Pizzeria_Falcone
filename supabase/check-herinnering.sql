-- Nakijken of de zaterdag-herinnering in #weekdoel gelopen is. Plak in de Supabase SQL Editor en klik Run (verandert niets).
-- Geen rijen = de taak staat niet ingepland: draai dan supabase/update-weekdoel-herstel.sql.
-- status "succeeded" wil enkel zeggen dat de taak liep, niet dat Discord het bericht aanvaardde.
-- Na update-weekdoel-herstel.sql zie je dat per week in: select * from weekdoel_herinneringen order by week desc;
select j.jobname, j.schedule, d.start_time at time zone 'Europe/Brussels' as gestart_brussel, d.status, d.return_message
from cron.job j
left join cron.job_run_details d on d.jobid = j.jobid
where j.jobname = 'falcone-weekdoel-herinnering'
order by d.start_time desc nulls last
limit 10;
