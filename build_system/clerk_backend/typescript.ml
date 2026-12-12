(* This file is part of the Catala build system, a specification language for
   tax and social benefits computation rules.

   Licensed under the Apache License, Version 2.0 (the "License"); you may not
   use this file except in compliance with the License. You may obtain a copy of
   the License at

   http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
   WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
   License for the specific language governing permissions and limitations under
   the License. *)

(** TypeScript backend.

    Generated modules import the runtime as an npm package
    ([@catala-lang/catala-runtime]). Clerk compiles the runtime once with [tsc]
    into [_build/libcatala/typescript/node_modules], so that both [tsc] and
    [node] resolve that name. "Linking" a program, as for Python, gathers its
    modules, the stdlib and the runtime in one directory, which [tsc] then type
    checks (in strict mode) and compiles; the runtime's [run-tests.js] runs its
    test scopes. *)

open Clerk_utils
open Catala_utils

let catala_flags_typescript = Var.make_vector "CATALA_FLAGS_TYPESCRIPT"
let tsc = Var.make_scalar "TSC"
let node = Var.make_scalar "NODE"
let runtime_package = "@catala-lang/catala-runtime"
let runtime_modules = ["index"; "runtime"; "dates"; "trace"; "run-tests"]

module Spec : Sig.Spec = struct
  open Var
  open File
  module Nj = Ninja_utils

  let name = "typescript"
  let src_extensions = ["ts"]
  let module_extensions = ["ts"]
  let obj_extension = "ts"
  let all_obj_extensions = ["ts"]
  let stdlib_subdir = ""

  let var_defs
      ~config
      ~autotest
      ~use_default_flags
      ~test_flags
      ~include_dirs:_
      ~trace =
    let catala_flags =
      Flags.catala_backend_flags ~autotest ~use_default_flags ~test_flags
        ~accepts_closure_conversion:false ~trace
    in
    let def v x = Var.def ~overrides:config.Clerk_cli.file.variables v x in
    [
      def catala_flags_typescript catala_flags;
      def tsc (lazy "tsc");
      def node (lazy "node");
    ]

  let package_dir stdbase = stdbase / name / "node_modules" / runtime_package

  let[@ocamlformat "disable"] rules =
    [
      Nj.rule "catala-typescript"
        ~command:[!!catala_exe; Nj.Expr.Word name; !!catala_flags; !!catala_flags_typescript;
                  !!catala_includes;
                  Nj.Expr.Word "-o"; !!output; Nj.Expr.Word "--"; !!input]
        ~description:[Nj.Expr.Word "<catala>"; Nj.Expr.Word name; Nj.Expr.Word "⇒"; !!output];
      Nj.rule "tsc-runtime"
        ~command:[!!tsc; Nj.Expr.Word "-p"; !!input; Nj.Expr.Word "--outDir"; !!dst]
        ~description:[Nj.Expr.Word "<tsc>"; Nj.Expr.Word runtime_package];
    ]

  let build_runtime ~config:_ ~stdbase =
    let src = !runtime / name in
    let pkg = package_dir stdbase in
    let outputs =
      List.concat_map
        (fun m ->
          [
            Nj.Expr.Word (pkg / "dist" / m -.- "js");
            Nj.Expr.Word (pkg / "dist" / m -.- "d.ts");
          ])
        runtime_modules
    in
    [
      Nj.build "phony"
        ~inputs:(Nj.Expr.Word (pkg / "package.json") :: outputs)
        ~outputs:
          [
            Nj.Expr.Word "@typescript/runtime/src";
            Nj.Expr.Word "@typescript/runtime/obj";
          ];
      Nj.build "copy"
        ~inputs:[Nj.Expr.Word (src / "package.json")]
        ~outputs:[Nj.Expr.Word (pkg / "package.json")];
      Nj.build "tsc-runtime"
        ~inputs:[Nj.Expr.Word (src / "tsconfig.json")]
        ~implicit_in:
          (List.map
             (fun m -> Nj.Expr.Word (src / "src" / m -.- "ts"))
             runtime_modules)
        ~vars:[Nj.Binding.make Var.dst (pkg / "dist")]
        ~outputs;
    ]

  let catala ?vars ~is_stdlib:_ ~inputs ~implicit_in ~has_scope_tests:_ =
    Seq.return
      (Nj.build "catala-typescript" ?vars ~inputs ~implicit_in
         ~outputs:[Common.target ~name "ts"])

  let build_object _ = Seq.empty

  let runtime_dir : File.t Lazy.t =
    lazy File.(Lazy.force Poll.runtime_dir / name / "src")

  let install_target ~config ~info target =
    Common.install_target_files ~name ~stdlib_subdir ~extensions:src_extensions
      ~config ~info target.Clerk_config.tname target ~copy_in:File.copy_in

  let install_runtime ~config =
    let dir = config.Clerk_cli.file.global.target_dir / name / Scan.libcatala in
    remove dir;
    ensure_dir dir;
    copy_dir ()
      ~filter:(fun f -> Filename.check_suffix f ".ts")
      ~src:(Lazy.force Poll.stdlib_dir / name)
      ~dst:dir

  let write_project_def ~config ~info:_ =
    File.(
      with_out_channel
        (config.Clerk_cli.file.global.target_dir / name / "package.json"))
    @@ fun oc ->
    Printf.fprintf oc
      "{\n\
      \  \"name\": %s,\n\
      \  \"version\": \"0.1.0\",\n\
      \  \"type\": \"module\",\n\
      \  \"dependencies\": { %s: \"*\" }\n\
       }\n"
      (String.quote
         (Option.value ~default:"catala-project"
            config.Clerk_cli.file.global.project_name))
      (String.quote runtime_package)

  let tsconfig =
    {json|{
  "compilerOptions": {
    "target": "ES2022",
    "module": "NodeNext",
    "moduleResolution": "NodeNext",
    "strict": true,
    "skipLibCheck": true,
    "noEmitOnError": true
  },
  "include": ["*.ts"]
}
|json}

  let linking_command ~build_dir ~var_bindings link_deps item target =
    (* The program's directory: its modules and those it uses, the stdlib (the
       generated modules import every stdlib module) and the runtime package.
       The command then type checks and compiles it. *)
    let tdir = Filename.remove_extension target in
    remove tdir;
    ensure_dir tdir;
    let libdir = build_dir / Scan.libcatala / name in
    copy_dir ()
      ~filter:(fun f -> Filename.check_suffix f ".ts")
      ~src:libdir ~dst:tdir;
    copy_dir () ~src:(libdir / "node_modules") ~dst:(tdir / "node_modules");
    List.iter
      (fun it ->
        if not it.Scan.is_stdlib then
          let f = Scan.target_file_name it in
          copy_in ~src:((build_dir / dirname f / name / basename f) -.- "ts")
            ~dir:tdir)
      (link_deps item);
    copy_in ~src:(target -.- "ts") ~dir:tdir;
    with_out_channel (tdir / "package.json") (fun oc ->
        output_string oc "{ \"type\": \"module\", \"private\": true }\n");
    with_out_channel (tdir / "tsconfig.json") (fun oc ->
        output_string oc tsconfig);
    Var.get var_bindings tsc @ ["-p"; tdir / "tsconfig.json"]

  let run_artifact
      ~config:_
      ~var_bindings
      ~test
      ~trace
      ?scope
      ?quiet
      src =
    let tdir = File.remove_extension src in
    let cmd =
      Var.get var_bindings node
      @ [
          tdir / "node_modules" / runtime_package / "dist" / "run-tests.js";
          tdir / Filename.basename tdir -.- "js";
        ]
      @ (if test && not Global.options.debug then ["--test"] else [])
      @ (if trace then ["--trace"] else [])
      @ Option.to_list scope
    in
    Message.debug "Executing artifact: '%s'..." (String.concat " " cmd);
    Clerk_cli.run_command_line ?quiet cmd
end

include Common.Make_backend (Spec)
