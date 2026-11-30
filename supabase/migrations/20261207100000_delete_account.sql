-- Eliminazione dell'account (#65).
--
-- `delete_my_account()` cancella l'utente che chiama e **tutto ciò che ha
-- scritto**, subito e senza ripensamento:
--
--   * i suoi spot, con tutto ciò che c'è sotto (commenti e "mi piace" degli
--     altri, segnalazioni, chat nate da quegli spot);
--   * i suoi commenti (e i "mi piace" ricevuti);
--   * le chat in cui è autore o commentatore, con i loro messaggi, per tutti
--     e due i lati;
--   * le chat con i canali, i "mi piace", le iscrizioni, le segnalazioni che
--     ha fatto e i blocchi che lo riguardano;
--   * il profilo e l'utente in `auth.users` (lo username si libera).
--
-- **Non si può eliminare un account che è proprietario di un canale**
-- (errore `SP003`): eliminare un canale porta via tutto ciò che contiene
-- (spot, news, eventi, chat degli altri), quindi deve essere una scelta fatta
-- prima, canale per canale, e non un effetto collaterale. L'app lo controlla
-- prima e mostra i canali da eliminare.
--
-- Perché la funzione cancella a mano spot e commenti: le chiavi esterne di
-- `spots.author_id`, `comments.author_id` e `channels.owner_id` verso
-- `profiles` non hanno la cascata; tutte le altre tabelle sì e seguono da sole
-- quando si cancella `auth.users` (che cancella `profiles`). Una tabella nuova
-- con una chiave verso `profiles` o `auth.users` deve avere
-- `on delete cascade`, o essere aggiunta qui.
--
-- Chi non ha sessione riceve `42501`. La funzione è `security definer`: gira
-- come il proprietario della migrazione, che può scrivere in `auth.users`
-- (l'app non usa mai la chiave `service_role`). La password attuale la chiede
-- l'app prima di chiamarla.

create function public.delete_my_account()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  if exists (select 1 from public.channels c where c.owner_id = v_uid) then
    raise exception 'the user owns channels' using errcode = 'SP003';
  end if;

  -- I commenti prima degli spot (a cascata sparirebbero comunque quelli degli
  -- altri sotto i suoi spot).
  delete from public.comments where author_id = v_uid;
  delete from public.spots where author_id = v_uid;

  -- Il resto (profilo, chat e messaggi, "mi piace", iscrizioni, segnalazioni,
  -- blocchi) segue per cascata.
  delete from auth.users where id = v_uid;
end;
$$;

revoke execute on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;
