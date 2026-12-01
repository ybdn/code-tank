-- Purges (story 6.6, FR35, AD-5 (6), AD-11, § 9) : droits ; purger_debit (24 h) ; purger_journaux (un an après la fin : publiee et archivee
-- depuis publiee_le, expiree depuis date_resultats, rien tant que la campagne n'est pas terminée) ; objets_abandonnes (réceptions
-- en_attente refusées après 3 tentatives ou 24 h, objets du bucket de plus de 24 h cités par aucun dépôt ni réception en attente).
-- Chaque borne de durée est testée juste avant (conservé) et juste après (purgé).
begin;
create extension if not exists pgtap with schema extensions;
select plan(18);

-- Droits.
select is_empty($$
  select f, r from unnest(array['public.purger_debit()', 'public.purger_journaux()', 'public.objets_abandonnes()']) f, unnest(array['anon', 'authenticated']) r
  where has_function_privilege(r, f, 'execute')
$$, 'anon et authenticated n''exécutent aucune purge');
select ok(has_function_privilege('service_role', 'public.purger_debit()', 'execute') and has_function_privilege('service_role', 'public.purger_journaux()', 'execute')
  and has_function_privilege('service_role', 'public.objets_abandonnes()', 'execute'), 'le rôle de service les exécute');
select is_empty($$select 1 from information_schema.routine_privileges where grantee = 'PUBLIC' and routine_name in ('purger_debit', 'purger_journaux', 'objets_abandonnes')$$,
  'PUBLIC n''en exécute aucune');

-- Débit : 23 h 59 reste, 24 h 01 part, quelle que soit l'empreinte.
insert into public.debit (empreinte, action, le) values
  (repeat('a', 64), 'p', now() - interval '23 hours 59 minutes'), (repeat('a', 64), 'p', now() - interval '24 hours 1 minute'),
  (repeat('b', 64), 'p', now() - interval '24 hours 1 minute');
set local role service_role;
select is(public.purger_debit(), 2, 'purger_debit rend le nombre de lignes effacées');
select is(public.purger_debit(), 0, 'second passage : rien');
reset role;
select is((select count(*) from public.debit where action = 'p'), 1::bigint, 'seule la ligne de 23 h 59 reste');

-- Journaux : un an moins un jour reste, un an plus un jour part ; brouillon et ouverte ne sont jamais terminées.
-- p1 publiee (pub. il y a 1 an - 1 jour), p2 publiee (1 an + 1 jour), p3 archivee (1 an + 1 jour), p4 expiree (échéance 1 an + 1 jour),
-- p5 expiree (échéance 1 an - 1 jour), p6 ouverte (échéance il y a 2 ans), p7 brouillon (idem).
insert into public.campagne (slug, titre, theme, brief, langages, visibilite, role_boss, max_participants, ouverture_inscriptions, cloture_depot, date_resultats)
select 'purge' || n, 'Titre ' || n, 'Thème', 'Brief', array['Go'], 'publique', 'joueur', 10, d - interval '20 days', d - interval '10 days', d
from (values (1, now() - interval '1 year' + interval '1 day'), (2, now() - interval '1 year' - interval '1 day'), (3, now() - interval '1 year' - interval '1 day'),
  (4, now() - interval '1 year' - interval '1 day'), (5, now() - interval '1 year' + interval '1 day'), (6, now() - interval '2 years'), (7, now() - interval '2 years')) v (n, d);
update public.campagne set statut = 'ouverte' where slug in ('purge1', 'purge2', 'purge3', 'purge6');
update public.campagne set statut = 'deliberation' where slug in ('purge1', 'purge2', 'purge3');
update public.campagne set statut = 'prete' where slug in ('purge1', 'purge2', 'purge3');
update public.campagne set statut = 'publiee', publiee_le = date_resultats where slug in ('purge1', 'purge2', 'purge3');
update public.campagne set statut = 'archivee' where slug = 'purge3';
update public.campagne set statut = 'expiree' where slug in ('purge4', 'purge5');
select set_config('t.p' || substr(slug, 6), id::text, true) from public.campagne where slug like 'purge%';
insert into public.engagement (campagne_id, version) select id, 'v1' from public.campagne where slug like 'purge%';
insert into public.telechargement (campagne_id) select id from public.campagne where slug like 'purge%';
set local role service_role;
select is(public.purger_journaux(), 6, 'purger_journaux rend le nombre de lignes effacées : trois campagnes, deux journaux chacune');
select is(public.purger_journaux(), 0, 'second passage : rien');
reset role;
select is((select string_agg(c.slug, ' ' order by c.slug) from public.campagne c where exists (select 1 from public.engagement e where e.campagne_id = c.id)),
  'purge1 purge5 purge6 purge7', 'engagement : publiée il y a un an moins un jour, expirée idem, ouverte et brouillon restent');
select is((select string_agg(c.slug, ' ' order by c.slug) from public.campagne c where exists (select 1 from public.telechargement t where t.campagne_id = c.id)),
  'purge1 purge5 purge6 purge7', 'telechargement : mêmes campagnes');
select is((select count(*) from public.campagne where slug like 'purge%'), 7::bigint, 'aucune campagne n''est touchée');

-- Envois abandonnés. Campagne po ; participations sans compte : o1 à o5 avec une réception, o6 avec un dépôt.
insert into public.campagne (slug, titre, theme, brief, langages, visibilite, role_boss, max_participants, ouverture_inscriptions, cloture_depot, date_resultats)
values ('purgeo', 'Titre', 'Thème', 'Brief', array['Go'], 'publique', 'joueur', 10, now(), now() + interval '5 days', now() + interval '10 days');
select set_config('t.po', id::text, true) from public.campagne where slug = 'purgeo';
insert into public.participation (id, campagne_id, connaissance_envoi_le)
select ('99600000-0000-4000-8000-0000000000f' || n)::uuid, current_setting('t.po')::uuid, now() from generate_series(1, 6) n;
-- Chemins : <campagne>/<participation>/<uuid>.zip, l'uuid du fichier fini par le numéro de la participation.
create function pg_temp.chemin(n integer, suffixe text default '.zip') returns text language sql as
  $$select current_setting('t.po') || '/99600000-0000-4000-8000-0000000000f' || n || '/99600000-0000-4000-8000-00000000000' || n || suffixe$$;
-- r1 : 3 tentatives (refusée) ; r2 : 2 tentatives, récente (reste) ; r3 : 24 h 01 (refusée) ; r4 : 23 h 59 (reste) ; r5 : déjà refusée.
insert into public.reception (participation_id, chemin_stockage, presentation, droit_declare_le, statut, tentatives, cree_le)
select ('99600000-0000-4000-8000-0000000000f' || n)::uuid, pg_temp.chemin(n), 'Présentation', now(), case n when 5 then 'refusee' else 'en_attente' end,
  case n when 1 then 3 when 2 then 2 when 5 then 3 else 0 end,
  case n when 3 then now() - interval '24 hours 1 minute' when 4 then now() - interval '23 hours 59 minutes' else now() end
from generate_series(1, 5) n;
insert into public.depot (participation_id, chemin_stockage, chemin_filtre, sha256, nb_fichiers, nb_tokens_estime, presentation, droit_declare_le)
values ('99600000-0000-4000-8000-0000000000f6', pg_temp.chemin(6), pg_temp.chemin(6, '.filtre.zip'), repeat('a', 64), 1, 100, 'Présentation', now());
-- Dépôts d'une campagne expirée (p8, zip et archive filtrée) et d'une archivée (p9) : ils gardent leurs chemins, le code doit être rendu.
insert into public.participation (id, campagne_id, connaissance_envoi_le)
select ('99600000-0000-4000-8000-0000000000f' || n)::uuid, current_setting(case n when 8 then 't.p4' else 't.p3' end)::uuid, now() from generate_series(8, 9) n;
insert into public.depot (participation_id, chemin_stockage, chemin_filtre, sha256, nb_fichiers, nb_tokens_estime, presentation, droit_declare_le)
select ('99600000-0000-4000-8000-0000000000f' || n)::uuid, pg_temp.chemin(n), pg_temp.chemin(n, '.filtre.zip'), repeat('a', 64), 1, 100, 'Présentation', now()
from generate_series(8, 9) n;
-- Objets du bucket, tous vieux de 25 h sauf les deux premiers (juste après et juste avant 24 h).
insert into storage.objects (bucket_id, name, created_at) values
  ('depots', current_setting('t.po') || '/99600000-0000-4000-8000-0000000000f7/99600000-0000-4000-8000-000000000071.zip', now() - interval '24 hours 1 minute'),
  ('depots', current_setting('t.po') || '/99600000-0000-4000-8000-0000000000f7/99600000-0000-4000-8000-000000000072.zip', now() - interval '23 hours 59 minutes'),
  ('depots', pg_temp.chemin(1), now() - interval '25 hours'),
  ('depots', pg_temp.chemin(2), now() - interval '25 hours'),
  ('depots', pg_temp.chemin(2, '.filtre.zip'), now() - interval '25 hours'),
  ('depots', pg_temp.chemin(4), now() - interval '25 hours'),
  ('depots', pg_temp.chemin(5), now() - interval '25 hours'),
  ('depots', pg_temp.chemin(6), now() - interval '25 hours'),
  ('depots', pg_temp.chemin(6, '.filtre.zip'), now() - interval '25 hours'),
  ('depots', pg_temp.chemin(8), now() - interval '25 hours'),
  ('depots', pg_temp.chemin(8, '.filtre.zip'), now() - interval '25 hours'),
  ('depots', pg_temp.chemin(9), now() - interval '25 hours');
create temp table passage (r jsonb);
grant all on passage to service_role;
set local role service_role;
insert into passage select public.objets_abandonnes();
insert into passage select public.objets_abandonnes();
reset role;
-- Premier passage : r1 (3 tentatives) et r3 (24 h 01) refusées ; r2 (2 tentatives) et r4 (23 h 59) restent ; r5 l'était déjà.
select is((select r -> 'refusees' from passage limit 1), '2'::jsonb, 'deux réceptions refusées : 3 tentatives, ou 24 h 01');
select is((select string_agg(statut, ' ' order by participation_id) from public.reception), 'refusee en_attente refusee en_attente refusee',
  'r2 (2 tentatives) et r4 (23 h 59) restent en attente');
select is((select motifs -> 0 ->> 'code' from public.reception where participation_id = '99600000-0000-4000-8000-0000000000f1'), 'CONTROLE_IMPOSSIBLE',
  'le motif du refus est CONTROLE_IMPOSSIBLE');
-- Objets rendus : l'orphelin de 24 h 01, le zip de r1 (refusée à l'instant) et celui de r5 (refusée), ceux des dépôts de la campagne
-- expirée (zip et filtré) et de l'archivée ; pas l'orphelin de 23 h 59, ni
-- les archives de r2 et r4 (en attente), ni celles du dépôt de la participation 6.
select is((select array(select jsonb_array_elements_text(r -> 'chemins') order by 1) from passage limit 1),
  array(select x from unnest(array[
    current_setting('t.po') || '/99600000-0000-4000-8000-0000000000f7/99600000-0000-4000-8000-000000000071.zip', pg_temp.chemin(1), pg_temp.chemin(5),
    pg_temp.chemin(8), pg_temp.chemin(8, '.filtre.zip'), pg_temp.chemin(9)]) x order by 1),
  'seuls les objets de plus de 24 h cités par aucun dépôt actif ni réception en attente sont rendus');
select is((select count(*) from (select r from passage limit 1) p, jsonb_array_elements_text(r -> 'chemins') c where c like '%f8/%' or c like '%f9/%'), 3::bigint,
  'le code d''une campagne expirée ou archivée, resté dans depot, est rendu');
select is((select r -> 'refusees' from passage offset 1), '0'::jsonb, 'second passage : plus rien à refuser');
select is((select jsonb_array_length(r -> 'chemins') from passage offset 1), 6, 'les objets non effacés sont rendus de nouveau');

select * from finish();
rollback;
