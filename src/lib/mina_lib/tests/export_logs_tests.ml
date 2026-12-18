(* Tests for [Mina_lib.Conf_dir.export_logs_to_tar]. *)

let%test_module "export_logs_to_tar" =
  ( module struct
    open Core
    open Async
    module Conf_dir = Mina_lib.Conf_dir

    let run f = Thread_safe.block_on_async_exn f

    (* A fresh config directory holding [files], removed afterwards. *)
    let with_conf_dir ?(files = []) f =
      let conf_dir = Filename.temp_dir "export_logs_test" "" in
      List.iter files ~f:(fun file ->
          Out_channel.write_all (conf_dir ^/ file) ~data:(file ^ "\n") ) ;
      Monitor.protect ~here:[%here]
        (fun () -> f conf_dir)
        ~finally:(fun () ->
          Deferred.ignore_m
            (Process.run ~prog:"rm" ~args:[ "-rf"; conf_dir ] ()) )

    let daemon_files =
      [ "mina.log"; "mina.log.0"; "mina-best-tip.log"; "mina.version" ]

    (* Archive members, without [hardware.info], which depends on the host. *)
    let tar_members tarfile =
      let%map lines =
        Process.run_lines_exn ~prog:"tar" ~args:[ "-tzf"; tarfile ] ()
      in
      List.filter lines ~f:(Fn.non (String.equal "hardware.info"))
      |> List.sort ~compare:String.compare

    let export_ok conf_dir =
      match%bind Conf_dir.export_logs_to_tar ~conf_dir with
      | Ok tarfile ->
          let%map members = tar_members tarfile in
          (tarfile, members)
      | Error err ->
          failwithf "export failed: %s" (Error.to_string_hum err) ()

    let is_error = function Ok _ -> false | Error _ -> true

    let%test_unit "exports logs, rotated logs and mina.version" =
      run (fun () ->
          with_conf_dir
            ~files:(daemon_files @ [ "notes.txt" ])
            (fun conf_dir ->
              let%map _tarfile, members = export_ok conf_dir in
              [%test_eq: string list] members
                (List.sort daemon_files ~compare:String.compare) ) )

    let%test_unit "archive is named after the export time" =
      run (fun () ->
          with_conf_dir ~files:daemon_files (fun conf_dir ->
              let%map tarfile, _members = export_ok conf_dir in
              [%test_eq: string] (Filename.dirname tarfile)
                (conf_dir ^/ "exported_logs") ;
              (* e.g. mina-daemon-logs-2026-12-18_15-40-02.tar.gz *)
              let name =
                String.chop_prefix_exn
                  (Filename.basename tarfile)
                  ~prefix:"mina-daemon-logs-"
                |> String.chop_suffix_exn ~suffix:".tar.gz"
              in
              match String.lsplit2 name ~on:'_' with
              | Some (date, time) ->
                  ignore (Date.of_string date : Date.t) ;
                  ignore
                    ( Time.Ofday.of_string
                        (String.tr time ~target:'-' ~replacement:':')
                      : Time.Ofday.t )
              | None ->
                  failwithf "unexpected archive name %s" name () ) )

    let%test_unit "directories named like logs are skipped" =
      run (fun () ->
          with_conf_dir ~files:daemon_files (fun conf_dir ->
              Core.Unix.mkdir (conf_dir ^/ "old.log") ;
              let%map _tarfile, members = export_ok conf_dir in
              [%test_eq: string list] members
                (List.sort daemon_files ~compare:String.compare) ) )

    let%test_unit "exports without mina.version" =
      run (fun () ->
          with_conf_dir ~files:[ "mina.log" ] (fun conf_dir ->
              let%map _tarfile, members = export_ok conf_dir in
              [%test_eq: string list] members [ "mina.log" ] ) )

    let%test_unit "missing config directory is an error" =
      run (fun () ->
          with_conf_dir (fun conf_dir ->
              let%map result =
                Conf_dir.export_logs_to_tar ~conf_dir:(conf_dir ^/ "missing")
              in
              assert (is_error result) ) )

    let%test_unit "temporary directory is removed when the export fails" =
      run (fun () ->
          with_conf_dir ~files:daemon_files (fun conf_dir ->
              (* A file where the exported_logs directory should be makes tar
                 fail. *)
              Out_channel.write_all (conf_dir ^/ "exported_logs") ~data:"" ;
              (* Temporary copies of the logs in /tmp. *)
              let tmp_log_copies () =
                let%map entries = Sys.ls_dir "/tmp" in
                List.filter entries ~f:(fun entry ->
                    String.is_prefix entry ~prefix:"mina"
                    && String.is_substring entry ~substring:"logs" )
                |> String.Set.of_list
              in
              let%bind before = tmp_log_copies () in
              let%bind result = Conf_dir.export_logs_to_tar ~conf_dir in
              assert (is_error result) ;
              let%map after = tmp_log_copies () in
              [%test_eq: string list] (Set.to_list (Set.diff after before)) [] ) )
  end )
