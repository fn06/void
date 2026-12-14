open Eio.Std

let ( / ) = Eio.Path.( / )
let tmpdir fs = Filename.temp_dir "void-" "" |> Eio.Path.(( / ) fs)

let () =
  Eio_posix.run @@ fun env ->
  Switch.run @@ fun sw ->
  let tmp = tmpdir env#fs in
  let proc = env#process_mgr in
  let args = [ "/bin/sh" ] in
  let maps =
    Void.default_maps ~subuid:(env#fs / "/etc/subuid")
      ~subgid:(env#fs / "/etc/subgid")
  in
  let net = Void.Network.pasta proc in
  let void =
    Void.Oci.to_void ~rootfs:tmp ~proc maps args
      "ocaml/opam:debian-13-ocaml-5.5"
  in
  let void = Void.network net void in
  let t = Void.spawn ~process_mgr:env#process_mgr ~sw void in
  let status = Promise.await (Void.exit_status t) in
  Eio.traceln "Status: %a" Void.pp_exit_status status
