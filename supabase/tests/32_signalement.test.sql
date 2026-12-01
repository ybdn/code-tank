-- Signaler et traiter un signalement (story 7.1, FR36, FR39) : droits de signalement, signaler, lister_signalements et
-- traiter_signalement par rôle (visiteur, service, compte en attente, suspendu, actif, admin), RLS (un compte ne lit que les siens,
-- aucune écriture directe), visibilité de la campagne revérifiée (brouillon, expirée, bloquée, invitation hors inscrits), limite de débit
-- par compte, traitement (état, décision, adresse de l'auteur rendue, une seule fois) et purge un an après le traitement.
-- aa admin ; a1 et a2 comptes actifs (a1 inscrit à c2) ; b1 en attente ; c1 suspendu. Campagnes : c1 ouverte publique, c2 ouverte sur
-- invitation, c3 brouillon, c4 expirée, c5 bloquée.
begin;
create extension if not exists pgtap with schema extensions;
select plan(51);

insert into auth.users (id, email)
select ('32000000-0000-4000-8000-0000000000' || h)::uuid, h || '@example.org' from unnest(array['aa', 'a1', 'a2', 'b1', 'c1']) h;
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, role, etat)
select ('32000000-0000-4000-8000-0000000000' || h)::uuid, '32' || h, 'sig_' || h, now(), '2026-11-25', now(), case h when 'aa' then 'admin' else 'membre' end,
  case h when 'b1' then 'en_attente' when 'c1' then 'suspendu' else 'actif' end
from unnest(array['aa', 'a1', 'a2', 'b1', 'c1']) h;
insert into public.campagne (slug, titre, theme, brief, langages, visibilite, role_boss, max_participants, ouverture_inscriptions, cloture_depot, date_resultats, jeton_invitation)
select 'sig' || n, 'Titre ' || n, 'Thème', 'Brief', array['Go'], case when n = 2 then 'invitation' else 'publique' end, 'joueur', 10,
  now() - interval '1 day', now() + interval '3 days', now() + interval '5 days', case when n = 2 then repeat('a', 64) end
from generate_series(1, 5) n;
update public.campagne set statut = 'ouverte' where slug in ('sig1', 'sig2', 'sig4', 'sig5');
update public.campagne set statut = 'expiree' where slug = 'sig4';
update public.campagne set bloquee_le = now(), motif_blocage = 'Bloquée' where slug = 'sig5';
select set_config('t.c' || substr(slug, 4), id::text, true) from public.campagne where slug like 'sig%';
insert into public.participation (campagne_id, compte_id, etat, connaissance_envoi_le)
values (current_setting('t.c2')::uuid, '32000000-0000-4000-8000-0000000000a1', 'inscrit', now());

-- Droits et table.
select is(c.relrowsecurity, true, 'RLS activée sur signalement') from pg_class c where c.oid = 'public.signalement'::regclass;
select is_empty($$
  select r from unnest(array['anon', 'authenticated', 'service_role']) r
  where has_table_privilege(r, 'public.signalement', 'insert,update,delete,truncate,references,trigger')
    or (r <> 'authenticated' and has_table_privilege(r, 'public.signalement', 'select'))
$$, 'aucune écriture directe, et seul authenticated lit');
select is(has_function_privilege('authenticated', 'public.signaler(uuid, text)', 'execute')
  and has_function_privilege('authenticated', 'public.lister_signalements()', 'execute')
  and has_function_privilege('authenticated', 'public.traiter_signalement(uuid, text)', 'execute'), true, 'authenticated exécute les trois fonctions');
select is_empty($$
  select r, f from unnest(array['anon', 'service_role']) r, unnest(array['public.signaler(uuid, text)', 'public.lister_signalements()',
    'public.traiter_signalement(uuid, text)']) f where has_function_privilege(r, f, 'execute')
$$, 'ni anon ni le rôle de service ne les exécutent');
select is_empty($$select 1 from information_schema.routine_privileges where grantee = 'PUBLIC'
  and routine_name in ('signaler', 'lister_signalements', 'traiter_signalement')$$, 'PUBLIC ne les exécute pas');

-- Refus : visiteur et service.
set local role anon;
select throws_ok($$select public.signaler(current_setting('t.c1')::uuid, 'Motif')$$, '42501', null, 'le visiteur ne signale rien');
select throws_ok($$select public.traiter_signalement(gen_random_uuid(), 'Décision')$$, '42501', null, 'le visiteur ne traite rien');
select throws_ok($$select * from public.lister_signalements()$$, '42501', null, 'le visiteur ne liste rien');
reset role;
set local role service_role;
select throws_ok($$select public.signaler(current_setting('t.c1')::uuid, 'Motif')$$, '42501', null, 'le rôle de service ne signale rien');
select throws_ok($$select public.traiter_signalement(gen_random_uuid(), 'Décision')$$, '42501', null, 'le rôle de service ne traite rien');
reset role;

-- Comptes qui ne signalent pas : en attente, suspendu.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"32000000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select throws_ok($$select public.signaler(current_setting('t.c1')::uuid, 'Motif')$$, 'P0001', 'Ton compte n''est pas actif.', 'un compte en attente ne signale pas');
select set_config('request.jwt.claims', '{"sub":"32000000-0000-4000-8000-0000000000c1","role":"authenticated"}', true);
select throws_ok($$select public.signaler(current_setting('t.c1')::uuid, 'Motif')$$, 'P0001', 'Ton compte n''est pas actif.', 'un compte suspendu ne signale pas');

-- Compte actif a2 : refus de règle, puis signalement de c1.
select set_config('request.jwt.claims', '{"sub":"32000000-0000-4000-8000-0000000000a2","role":"authenticated"}', true);
select throws_ok($$select public.signaler(current_setting('t.c1')::uuid, '  ')$$, 'P0001', 'Le motif fait 1 à 500 caractères.', 'motif vide : refus');
select throws_ok($$select public.signaler(current_setting('t.c1')::uuid, repeat('x', 501))$$, 'P0001', 'Le motif fait 1 à 500 caractères.', 'motif de 501 caractères : refus');
select throws_ok($$select public.signaler(gen_random_uuid(), 'Motif')$$, 'CT404', 'Campagne introuvable.', 'campagne inconnue : introuvable');
select throws_ok($$select public.signaler(current_setting('t.c2')::uuid, 'Motif')$$, 'CT404', 'Campagne introuvable.', 'invitation sans être inscrit : introuvable');
select throws_ok($$select public.signaler(current_setting('t.c3')::uuid, 'Motif')$$, 'CT404', 'Campagne introuvable.', 'brouillon : introuvable');
select throws_ok($$select public.signaler(current_setting('t.c4')::uuid, 'Motif')$$, 'CT404', 'Campagne introuvable.', 'campagne expirée : introuvable');
select throws_ok($$select public.signaler(current_setting('t.c5')::uuid, 'Motif')$$, 'CT404', 'Campagne introuvable.', 'campagne bloquée : introuvable');
select lives_ok($$select public.signaler(current_setting('t.c1')::uuid, '  Contenu douteux  ')$$, 'a2 signale c1 (publique)');
select is((select etat || ':' || lien || ':' || motif || ':' || (auteur_id = '32000000-0000-4000-8000-0000000000a2') from public.signalement), 'ouvert:/campagnes/sig1:Contenu douteux:true',
  'signalement ouvert, lien posé par la base, motif rogné, auteur a2');
select throws_ok($$insert into public.signalement (auteur_id, campagne_id, lien, motif) values ('32000000-0000-4000-8000-0000000000a2', current_setting('t.c1')::uuid, '/x', 'x')$$,
  '42501', null, 'aucune écriture directe');
select throws_ok($$select * from public.lister_signalements()$$, 'P0001', 'Réservé à l''administration.', 'un membre ne liste pas les signalements');
select throws_ok($$select public.traiter_signalement((select id from public.signalement), 'Décision')$$, 'P0001', 'Réservé à l''administration.', 'un membre ne traite pas, pas même le sien');

-- Limite de débit : 5 par 24 h et par compte (a2 en a déjà fait un).
select lives_ok($$select public.signaler(current_setting('t.c1')::uuid, 'Motif ' || n) from generate_series(2, 5) n$$, 'quatre autres signalements passent');
select throws_ok($$select public.signaler(current_setting('t.c1')::uuid, 'Motif 6')$$, 'CT429', 'Trop de signalements depuis ton compte. Réessaie plus tard.', 'le sixième est refusé');
-- a1, inscrit à c2 (invitation), a son propre compte de limite.
select set_config('request.jwt.claims', '{"sub":"32000000-0000-4000-8000-0000000000a1","role":"authenticated"}', true);
select lives_ok($$select public.signaler(current_setting('t.c2')::uuid, 'Sur invitation')$$, 'a1, inscrit, signale la campagne sur invitation');
select is((select count(*) from public.signalement), 1::bigint, 'a1 ne lit que son signalement');
select set_config('request.jwt.claims', '{"sub":"32000000-0000-4000-8000-0000000000a2","role":"authenticated"}', true);
select is((select count(*) from public.signalement), 5::bigint, 'a2 ne lit que les siens');
reset role;
select is((select count(*) from public.signalement), 6::bigint, 'six signalements en tout');

-- Admin : refus de règle, liste, traitement.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"32000000-0000-4000-8000-0000000000aa","role":"authenticated"}', true);
select is((select count(*) from public.signalement), 0::bigint, 'même l''admin ne lit aucun signalement en direct');
select set_config('t.s1', (select id::text from public.lister_signalements() where motif = 'Sur invitation'), true);
select throws_ok($$select public.traiter_signalement(current_setting('t.s1')::uuid, '  ')$$, 'P0001', 'La décision fait 1 à 500 caractères.', 'décision vide : refus');
select throws_ok($$select public.traiter_signalement(current_setting('t.s1')::uuid, repeat('x', 501))$$, 'P0001', 'La décision fait 1 à 500 caractères.', 'décision de 501 caractères : refus');
select throws_ok($$select public.traiter_signalement(gen_random_uuid(), 'Décision')$$, 'P0001', 'Signalement introuvable.', 'signalement inconnu : refus');
select is((select email || ':' || titre from public.traiter_signalement(current_setting('t.s1')::uuid, '  Campagne bloquée  ')), 'a1@example.org:Titre 2', 'traitement : l''adresse de l''auteur et le titre de la campagne sont rendus');
select throws_ok($$select public.traiter_signalement(current_setting('t.s1')::uuid, 'Encore')$$, 'P0001', 'Ce signalement est déjà traité.', 'un second traitement est refusé');
select is((select string_agg(etat, ',' order by ordre) from (select etat, row_number() over () ordre from public.lister_signalements()) l), 'ouvert,ouvert,ouvert,ouvert,ouvert,traite',
  'lister_signalements : les ouverts d''abord, le traité en dernier');
select is((select theme || ':' || brief from public.lister_signalements() where motif = 'Sur invitation' or motif = 'Contenu douteux' limit 1), 'Thème:Brief', 'lister_signalements rend le thème et le brief de la campagne');
reset role;
select is((select etat || ':' || decision || ':' || (traite_le is not null) from public.signalement where id = current_setting('t.s1')::uuid), 'traite:Campagne bloquée:true', 'état, décision (rognée) et date posés');

-- Purge : un an moins un jour reste, un an plus un jour part ; un ouvert très ancien reste.
update public.signalement set traite_le = now() - interval '1 year' + interval '1 day' where id = current_setting('t.s1')::uuid;
insert into public.signalement (etat, auteur_id, campagne_id, lien, motif, decision, cree_le, traite_le)
values ('traite', '32000000-0000-4000-8000-0000000000a1', current_setting('t.c1')::uuid, '/campagnes/sig1', 'Vieux', 'Vu', now() - interval '2 years', now() - interval '1 year' - interval '1 day');
update public.signalement set cree_le = now() - interval '3 years' where motif = 'Motif 2';
set local role service_role;
select is(public.purger_journaux(), 1, 'purger_journaux efface le signalement traité depuis un an et un jour');
reset role;
select is((select count(*) from public.signalement), 6::bigint, 'le traité d''il y a un an moins un jour et les ouverts restent');
select is((select count(*) from public.signalement where motif = 'Vieux'), 0::bigint, 'le vieux traité est parti');

-- Un signalement part avec son auteur et avec sa campagne.
delete from public.campagne where slug = 'sig2';
select is((select count(*) from public.signalement), 5::bigint, 'la campagne supprimée emporte son signalement');
delete from auth.users where id = '32000000-0000-4000-8000-0000000000a2';
select is((select count(*) from public.signalement), 0::bigint, 'le compte supprimé emporte ses signalements');

-- Boss juge (bj) et Boss joueur (bp) : actifs, ils signalent selon la règle (ici c1 publique, et la campagne de bp) ; ni liste ni traitement.
insert into auth.users (id, email) values ('32000000-0000-4000-8000-0000000000b3', 'bj@example.org'), ('32000000-0000-4000-8000-0000000000b4', 'bp@example.org');
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, role, etat) values
  ('32000000-0000-4000-8000-0000000000b3', '32bj', 'sig_bj', now(), '2026-11-25', now(), 'membre', 'actif'),
  ('32000000-0000-4000-8000-0000000000b4', '32bp', 'sig_bp', now(), '2026-11-25', now(), 'membre', 'actif');
insert into public.campagne (slug, boss_id, titre, theme, brief, langages, visibilite, role_boss, max_participants, ouverture_inscriptions, cloture_depot, date_resultats)
values ('sig6', '32000000-0000-4000-8000-0000000000b3', 'Titre 6', 'Thème', 'Brief', array['Go'], 'publique', 'juge', 10, now() - interval '1 day', now() + interval '3 days', now() + interval '5 days'),
  ('sig7', '32000000-0000-4000-8000-0000000000b4', 'Titre 7', 'Thème', 'Brief', array['Go'], 'publique', 'joueur', 10, now() - interval '1 day', now() + interval '3 days', now() + interval '5 days');
update public.campagne set statut = 'ouverte' where slug in ('sig6', 'sig7');
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"32000000-0000-4000-8000-0000000000b3","role":"authenticated"}', true);
select lives_ok($$select public.signaler(current_setting('t.c1')::uuid, 'Vu par un Boss juge')$$, 'un Boss juge signale la campagne d''un autre');
select throws_ok($$select * from public.lister_signalements()$$, 'P0001', 'Réservé à l''administration.', 'un Boss juge ne liste pas les signalements');
select throws_ok($$select public.traiter_signalement((select id from public.signalement), 'Décision')$$, 'P0001', 'Réservé à l''administration.', 'un Boss juge ne traite pas');
select set_config('request.jwt.claims', '{"sub":"32000000-0000-4000-8000-0000000000b4","role":"authenticated"}', true);
select lives_ok($$select public.signaler((select id from public.campagne where slug = 'sig7'), 'Ma propre campagne')$$, 'un Boss joueur signale aussi, même sa campagne');
select throws_ok($$select * from public.lister_signalements()$$, 'P0001', 'Réservé à l''administration.', 'un Boss joueur ne liste pas les signalements');
select throws_ok($$select public.traiter_signalement(gen_random_uuid(), 'Décision')$$, 'P0001', 'Réservé à l''administration.', 'un Boss joueur ne traite pas');
reset role;
select is((select count(*) from public.signalement), 2::bigint, 'les deux signalements de Boss sont posés, rien n''est traité');

select * from finish();
rollback;
