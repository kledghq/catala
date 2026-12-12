(* This file is part of the Catala compiler, a specification language for tax
   and social benefits computation rules.

   Licensed under the Apache License, Version 2.0 (the "License"); you may not
   use this file except in compliance with the License. You may obtain a copy of
   the License at

   http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
   WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
   License for the specific language governing permissions and limitations under
   the License. *)

(** TypeScript backend: translates the statement calculus into typed TypeScript
    (see [runtimes/typescript] for the runtime). *)

open Shared_ast

val renaming : Renaming.t
val op_needs_pos : 'a operator -> naked_typ -> bool

val default_runtime_module : string
(** The import path of the runtime when none is given. *)

val format_program :
  ?runtime_module:string ->
  ?import_ext:string ->
  Format.formatter ->
  Ast.program ->
  TypeIdent.t list ->
  unit
(** [runtime_module] is the import path of the runtime; [import_ext] the
    extension of relative module imports (default [.js], as Node needs; empty
    for bundlers). *)
