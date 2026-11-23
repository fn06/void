let ( / ) = Eio.Path.( / )
let replace_slashes = String.map (function '/' | ':' -> '-' | c -> c)

(* In order to successfully untar images, we need to be able to
   do things like set the effective UID bit on executables like `sudo` etc.

   To do this rootlessly, we need to actaully run the tar command in
   a new user namespace. Luckily, we can use void processes to do just that! *)

let untar ~process_mgr ~fs tmpdir =
  let subuid = fs / "/etc/subuid" in
  let subgid = fs / "/etc/subgid" in
  let uids, gids = Void.default_maps ~subuid ~subgid in
  let r, w = Unix.pipe ~cloexec:true () in
  let argv =
    [|
      "tar";
      "-xf";
      Filename.concat tmpdir "image.tar.gz";
      "-C";
      Filename.concat tmpdir "rootfs";
    |]
  in
  let actions =
    [
      Eio_unix.Private.Fork_action.inherit_fds
        [
          (0, Eio_unix.Fd.stdin, `Blocking);
          (1, Eio_unix.Fd.stdout, `Blocking);
          (2, Eio_unix.Fd.stderr, `Blocking);
        ];
      Void.Private.Fork_actions.pause r;
      Eio_unix.Private.Fork_action.execve
        "/nix/store/066fzlsj0wdq2sqxjrksysfxyr4r5f72-gnutar-1.35/bin/tar" ~argv
        ~env:(Eio.Process.environment process_mgr);
    ]
  in
  let run_before_return pid =
    Void.Private.Fork_actions.configure_user_namespace ~process_mgr ~pid uids
      gids;
    let i = Unix.write_substring w "!" 0 1 in
    assert (i = 1);
    Unix.close w
  in
  match Void.Private.fork_actions ~run_before_return actions with
  | 0, _ -> ()
  | pid, _ -> (
      match Unix.waitpid [] pid with
      | _, Unix.WEXITED 0 -> Eio.traceln "Successfully untarred"
      | _, v ->
          Eio.traceln "Untarring: %a" Void.pp_exit_status v;
          exit 127)

let get_image ~fs ~proc image =
  let tmpdir = Filename.temp_dir "void" (replace_slashes image) in
  Eio.traceln "Extracting %s to %s..." image tmpdir;
  let container_id =
    Eio.Process.parse_out proc Eio.Buf_read.take_all
      [ "docker"; "run"; "-d"; image ]
    |> String.trim
  in
  Eio.traceln "Container %s" container_id;
  let () =
    Eio.Process.run proc
      [
        "docker";
        "export";
        container_id;
        "-o";
        Filename.concat tmpdir "image.tar.gz";
      ]
  in
  Eio.traceln "Untarring...";
  Eio.Path.mkdir ~perm:0o777 Eio.Path.(fs / tmpdir / "rootfs");
  untar ~process_mgr:proc ~fs tmpdir;
  Filename.concat tmpdir "rootfs"
