-- =====================================================================
-- KINGS OF THE COURT — 1700 FIX: STORAGE UPLOAD POLICIES
-- Inside "exists (select 1 from public.teams t where t.id = ...foldername(name))"
-- the bare "name" resolved to teams.name (the team's name), not to the
-- uploaded file's name, so the check never matched and every upload to
-- team-logos, payment-receipts, tournament-logos/banners and documents was
-- refused — even for administrators. The file name is now qualified as
-- objects.name. (player-photos worked because players has no "name" column.)
-- =====================================================================

drop policy if exists kotc_tournament_media_write on storage.objects;
create policy kotc_tournament_media_write on storage.objects for insert to authenticated
  with check (bucket_id in ('tournament-logos', 'tournament-banners') and private.is_admin()
              and exists (select 1 from public.tournaments t
                          where t.id = private.try_uuid((storage.foldername(objects.name))[1])));

drop policy if exists kotc_team_logo_write on storage.objects;
create policy kotc_team_logo_write on storage.objects for insert to authenticated
  with check (bucket_id = 'team-logos'
              and exists (select 1 from public.teams t where t.id = private.try_uuid((storage.foldername(objects.name))[1]))
              and (private.is_admin() or private.is_team_captain(private.try_uuid((storage.foldername(objects.name))[1]))));

drop policy if exists kotc_receipts_write on storage.objects;
create policy kotc_receipts_write on storage.objects for insert to authenticated
  with check (bucket_id = 'payment-receipts'
              and exists (select 1 from public.teams t where t.id = private.try_uuid((storage.foldername(objects.name))[1]))
              and (private.is_admin() or private.is_team_captain(private.try_uuid((storage.foldername(objects.name))[1]))));

drop policy if exists kotc_documents_write on storage.objects;
create policy kotc_documents_write on storage.objects for insert to authenticated
  with check (bucket_id = 'documents' and private.is_admin()
              and exists (select 1 from public.tournaments t
                          where t.id = private.try_uuid((storage.foldername(objects.name))[1])));

drop policy if exists kotc_player_photo_write on storage.objects;
create policy kotc_player_photo_write on storage.objects for insert to authenticated
  with check (bucket_id = 'player-photos'
              and exists (select 1 from public.players p where p.id = private.try_uuid((storage.foldername(objects.name))[1]))
              and (private.is_admin()
                   or private.try_uuid((storage.foldername(objects.name))[1]) = private.my_player_id()
                   or private.is_captain_of_player(private.try_uuid((storage.foldername(objects.name))[1]))));
