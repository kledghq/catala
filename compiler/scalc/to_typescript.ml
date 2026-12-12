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

(** Translates the statement calculus into typed TypeScript, which runs on the
    runtime in [runtimes/typescript]. Integers and money are [bigint] (money in
    cents) and decimals exact rationals, so no value is ever truncated. *)

open Catala_utils
open Shared_ast
open Ast
module Runtime = Catala_runtime

(* {1 Names} *)

let ts_keywords =
  [
    "break";
    "case";
    "catch";
    "class";
    "const";
    "continue";
    "debugger";
    "default";
    "delete";
    "do";
    "else";
    "enum";
    "export";
    "extends";
    "false";
    "finally";
    "for";
    "function";
    "if";
    "import";
    "in";
    "instanceof";
    "new";
    "null";
    "return";
    "super";
    "switch";
    "this";
    "throw";
    "true";
    "try";
    "typeof";
    "var";
    "void";
    "while";
    "with";
    "as";
    "implements";
    "interface";
    "let";
    "package";
    "private";
    "protected";
    "public";
    "static";
    "yield";
    "any";
    "boolean";
    "constructor";
    "declare";
    "get";
    "module";
    "require";
    "number";
    "set";
    "string";
    "symbol";
    "type";
    "from";
    "of";
    "await";
    "async";
    "undefined";
    "arguments";
    "eval";
    "Object";
    "Array";
    "Error";
    "Function";
    "Date";
    "Math";
    "JSON";
    "Number";
    "String";
    "Boolean";
    "BigInt";
    "Promise";
    "Map";
    "Set";
    "Symbol";
    "R";
    "__tests";
  ]

(** Like [String.to_camel_case], but an underscore between two digits is kept:
    [cgi_287_2026] gives [Cgi287_2026], not [Cgi2872026]. *)
let camel s =
  let s = String.to_id s in
  let n = String.length s in
  let out = Buffer.create n in
  let up = ref true in
  let digit c = c >= '0' && c <= '9' in
  String.iteri
    (fun i c ->
      if c = '_' then
        if
          Buffer.length out > 0
          && i < n - 1
          && digit s.[i - 1]
          && digit s.[i + 1]
        then Buffer.add_char out '_'
        else up := true
      else
        let c = if c = '-' then '_' else c in
        Buffer.add_char out (if !up then Char.uppercase_ascii c else c);
        up := false)
    s;
  Buffer.contents out

let lower_camel s =
  let c = camel s in
  if c = "" then c else String.uncapitalize_ascii c

let renaming =
  Renaming.program () ~reserved:ts_keywords ~skip_constant_binders:false
    ~constant_binder_name:None ~namespaced_fields:true ~namespaced_constrs:true
    ~prefix_module:false ~modnames_conflict:false ~f_var:lower_camel
    ~f_field:lower_camel ~f_struct:camel ~f_enum:camel ~f_constr:camel

(** Which operators get their source position as first argument. Comparisons on
    numbers, booleans and dates cannot fail, so they do not need one. *)
let op_needs_pos (type a) (op : a Op.t) ty =
  match op with
  | Div_int_int | Div_rat_rat | Div_mon_mon | Div_mon_int | Div_mon_rat
  | Div_dur_dur | Add_dat_dur _ | Sub_dat_dur _ | Sort _ | Map2
  | ValueFromJson _ ->
    true
  | Op.Eq | Lt | Lte | Gt | Gte -> (
    match ty with
    | TLit (TUnit | TBool | TInt | TMoney | TRat | TDate) -> false
    | _ -> true)
  | _ -> false

(** JavaScript string literal; UTF-8 bytes are kept as is. *)
let js_string s =
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  String.iter
    (function
      | '"' -> Buffer.add_string b "\\\""
      | '\\' -> Buffer.add_string b "\\\\"
      | '\n' -> Buffer.add_string b "\\n"
      | '\r' -> Buffer.add_string b "\\r"
      | '\t' -> Buffer.add_string b "\\t"
      | c when Char.code c < 0x20 ->
        Buffer.add_string b (Printf.sprintf "\\u%04x" (Char.code c))
      | c -> Buffer.add_char b c)
    s;
  Buffer.add_char b '"';
  Buffer.contents b

let pp_list ?(sep = ", ") f ppf l =
  Format.pp_print_list
    ~pp_sep:(fun ppf () -> Format.pp_print_string ppf sep)
    f ppf l

let format_qualified
    (type id)
    (module Id : Uid.Qualified with type t = id)
    ctx
    ppf
    (s : id) =
  let rec shorten_rpath = function
    | m :: _ when ModuleName.Map.mem m ctx.modules -> [m]
    | m :: r -> m :: shorten_rpath r
    | [] -> []
  in
  let path = List.rev (shorten_rpath (List.rev (Id.path s))) in
  List.iter
    (fun m ->
      VarName.format ppf (ModuleName.Map.find m ctx.modules);
      Format.pp_print_char ppf '.')
    path;
  Format.pp_print_string ppf (Id.base s)

let format_struct = format_qualified (module StructName)

(** The decoder an external module exports for one of its types: [Text] gives
    [TextFromJson]. *)
let format_from_json ctx ppf t =
  Format.fprintf ppf "%aFromJson" (format_qualified (module AbstractType) ctx) t

let format_enum = format_qualified (module EnumName)

(* {1 Source positions}

   Positions are hoisted to module-level constants so that a call does not
   allocate them again. *)

let positions : (string, int) Hashtbl.t = Hashtbl.create 97
let positions_order : string list ref = ref []

let pos_literal p =
  Printf.sprintf "R.pos(%s, %d, %d, %d, %d, [%s])"
    (js_string (Pos.get_file p))
    (Pos.get_start_line p) (Pos.get_start_column p) (Pos.get_end_line p)
    (Pos.get_end_column p)
    (String.concat ", " (List.map js_string (Pos.get_law_info p)))

let format_pos ppf p =
  let lit = pos_literal p in
  let n =
    match Hashtbl.find_opt positions lit with
    | Some n -> n
    | None ->
      let n = Hashtbl.length positions in
      Hashtbl.add positions lit n;
      positions_order := lit :: !positions_order;
      n
  in
  Format.fprintf ppf "$P%d" n

(* {1 Types} *)

let rec format_typ ctx ppf (typ : typ) : unit =
  let fmt = format_typ ctx in
  match Mark.remove typ with
  | TLit TUnit -> Format.pp_print_string ppf "R.Unit"
  | TLit TMoney -> Format.pp_print_string ppf "R.Money"
  | TLit TInt -> Format.pp_print_string ppf "R.Integer"
  | TLit TRat -> Format.pp_print_string ppf "R.Decimal"
  | TLit TDate -> Format.pp_print_string ppf "R.CDate"
  | TLit TDuration -> Format.pp_print_string ppf "R.Duration"
  | TLit TBool -> Format.pp_print_string ppf "boolean"
  | TLit TPos -> Format.pp_print_string ppf "R.SourcePosition"
  | TTuple ts -> Format.fprintf ppf "readonly [%a]" (pp_list fmt) ts
  | TStruct s -> format_struct ctx ppf s
  | TOption t -> Format.fprintf ppf "R.Option<%a>" fmt t
  | TDefault t -> fmt ppf t
  | TEnum e -> format_enum ctx ppf e
  | TAbstract t -> format_qualified (module AbstractType) ctx ppf t
  | TArrow (args, ret) ->
    Format.fprintf ppf "((%a) => %a)"
      (pp_list (fun ppf (i, t) -> Format.fprintf ppf "a%d: %a" i fmt t))
      (List.mapi (fun i t -> i, t) args)
      fmt ret
  | TArray t -> Format.fprintf ppf "readonly (%a)[]" fmt t
  | TVar _ -> Format.pp_print_string ppf "any"
  | TForAll tb ->
    let _, t = Bindlib.unmbind tb in
    fmt ppf t
  | TClosureEnv -> Format.pp_print_string ppf "unknown"
  | TError -> assert false

let is_option e = EnumName.equal e ConstantNames.option_enum

(* {1 Traces}

   With [--trace], the generated code records the execution trace that the
   interpreter and the OCaml runtime print as JSON. The static part of each
   trace element (its kind and position) is serialized here, by the OCaml
   runtime's own printer; the TypeScript runtime adds the value and the
   sub-trace. Values are serialized by functions generated from their types,
   since integers and money are both [bigint] at run time. *)

let tracing () = Global.options.trace <> None

(** JSON of a trace element up to its position: [{"element":...,"pos":...]. *)
let trace_head (tag, pos) =
  let json =
    Runtime.Json.trace
      [
        {
          Runtime.kind = Interpreter.tag_to_runtime tag;
          pos = Expr.pos_to_runtime pos;
          value = None;
          sub_trace = [];
        };
      ]
  in
  (* Drop the enclosing "[" and the closing "}]" *)
  String.sub json 1 (String.length json - 3)

(** Name of the JSON serializer generated for a structure or an enumeration. *)
let format_json_name
    (type id)
    (module Id : Uid.Qualified with type t = id)
    ctx
    ppf
    (s : id) =
  let qualified = Format.asprintf "%a" (format_qualified (module Id) ctx) s in
  match String.rindex_opt qualified '.' with
  | None -> Format.fprintf ppf "$J_%s" qualified
  | Some i ->
    Format.fprintf ppf "%s$J_%s"
      (String.sub qualified 0 (i + 1))
      (String.sub qualified (i + 1) (String.length qualified - i - 1))

let rec format_json ctx ppf (typ : typ) : unit =
  let fmt = format_json ctx in
  match Mark.remove typ with
  | TLit TUnit -> Format.pp_print_string ppf "R.J.unit"
  | TLit TBool -> Format.pp_print_string ppf "R.J.bool"
  | TLit TInt -> Format.pp_print_string ppf "R.J.int"
  | TLit TMoney -> Format.pp_print_string ppf "R.J.money"
  | TLit TRat -> Format.pp_print_string ppf "R.J.dec"
  | TLit TDate -> Format.pp_print_string ppf "R.J.date"
  | TLit TDuration -> Format.pp_print_string ppf "R.J.dur"
  | TLit TPos -> Format.pp_print_string ppf "R.J.pos"
  | TTuple ts -> Format.fprintf ppf "R.J.tuple([%a])" (pp_list fmt) ts
  | TArray t -> Format.fprintf ppf "R.J.list(%a)" fmt t
  | TOption t -> Format.fprintf ppf "R.J.option(%a)" fmt t
  | TDefault t -> fmt ppf t
  | TStruct s -> format_json_name (module StructName) ctx ppf s
  | TEnum e when not (is_option e) ->
    format_json_name (module EnumName) ctx ppf e
  | TAbstract _ -> Format.pp_print_string ppf "R.J.external"
  | TArrow _ -> Format.pp_print_string ppf "R.J.fun"
  | TEnum _ | TVar _ | TForAll _ | TClosureEnv ->
    Format.pp_print_string ppf "R.J.any"
  | TError -> assert false

(** Types of the variables in scope, for the values of trace elements. *)
let var_types : typ VarName.Map.t ref = ref VarName.Map.empty

let add_var_type v t = var_types := VarName.Map.add v t !var_types

(* {1 Expressions} *)

(** Bigint values are written as [BigInt(...)] calls rather than [123n]
    literals, which TypeScript rejects below target ES2020. Values beyond 2^53
    go through a string so that no precision is lost. *)
let format_bigint ppf i =
  let s = Runtime.integer_to_string i in
  if String.length s <= 15 then Format.fprintf ppf "BigInt(%s)" s
  else Format.fprintf ppf "BigInt(\"%s\")" s

let format_lit ppf (l : lit) =
  match l with
  | LBool b -> Format.pp_print_bool ppf b
  | LInt i -> format_bigint ppf i
  | LUnit -> Format.pp_print_string ppf "R.UNIT"
  | LRat q -> Format.fprintf ppf "R.Decimal.of(%s)" (js_string (Q.to_string q))
  | LMoney m -> format_bigint ppf m
  | LDate d ->
    Format.fprintf ppf "R.date(%d, %d, %d)"
      (Runtime.integer_to_int (Runtime.year_of_date d))
      (Runtime.integer_to_int (Runtime.month_number_of_date d))
      (Runtime.integer_to_int (Runtime.day_of_month_of_date d))
  | LDuration d ->
    let y, m, dd = Runtime.duration_to_years_months_days d in
    Format.fprintf ppf "R.duration(%d, %d, %d)" y m dd

let constructor_index ctx enum cons =
  let rec idx i = function
    | [] -> 0
    | (c, _) :: r -> if EnumConstructor.equal c cons then i else idx (i + 1) r
  in
  idx 0
    (EnumConstructor.Map.bindings
       (EnumName.Map.find enum ctx.decl_ctx.ctx_enums))

let rounding = function
  | Runtime.RoundUp -> "R.DateRounding.RoundUp"
  | Runtime.RoundDown -> "R.DateRounding.RoundDown"
  | Runtime.AbortOnRound -> "R.DateRounding.AbortOnRound"

let last_typ tys =
  match List.rev tys with t :: _ -> Some (Mark.remove t) | [] -> None

let rec format_expr ctx ppf (e : expr) : unit =
  let fe = format_expr ctx in
  let call name args = Format.fprintf ppf "%s(%a)" name (pp_list fe) args in
  match Mark.remove e with
  | EVar v -> VarName.format ppf v
  | EFunc f -> FuncName.format ppf f
  | EStruct { fields; _ } ->
    Format.fprintf ppf "{ %a }"
      (pp_list (fun ppf (f, e) ->
           Format.fprintf ppf "%a: %a" StructField.format f fe e))
      (StructField.Map.bindings fields)
  | EStructFieldAccess { e1; field; _ } ->
    Format.fprintf ppf "%a.%a" fe e1 StructField.format field
  | ETuple es -> Format.fprintf ppf "[%a] as const" (pp_list fe) es
  | ETupleAccess { e1 = (ETuple _, _) as e1; index; _ } ->
    (* [[a, b] as const[0]] would parse [const[0]] as a type *)
    Format.fprintf ppf "(%a)[%d]" fe e1 index
  | ETupleAccess { e1; index; _ } -> Format.fprintf ppf "%a[%d]" fe e1 index
  | EInj { cons; name; _ }
    when is_option name && EnumConstructor.equal cons ConstantNames.none_constr
    ->
    Format.pp_print_string ppf "R.absent"
  | EInj { e1; cons; name; _ } when is_option name ->
    ignore cons;
    Format.fprintf ppf "R.present(%a)" fe e1
  | EInj { e1; cons; name; _ } ->
    Format.fprintf ppf "R.inj(%s, %a, %d)"
      (js_string (Format.asprintf "%a" EnumConstructor.format cons))
      fe e1
      (constructor_index ctx name cons)
  | EArray { elts; _ } -> Format.fprintf ppf "[%a]" (pp_list fe) elts
  | ELit l -> format_lit ppf l
  | EPosLit -> format_pos ppf (Mark.get e)
  | EExternal { modname; name } ->
    Format.fprintf ppf "%a.%s" VarName.format (Mark.remove modname)
      (Mark.remove name)
  | EApp { f; args; _ } -> Format.fprintf ppf "%a(%a)" fe f (pp_list fe) args
  | EAppOp { op = op, _; args; tys } -> (
    let bin s = function
      | [a; b] -> Format.fprintf ppf "(%a %s %a)" fe a s fe b
      | _ -> assert false
    in
    let cmp_native s args =
      match last_typ tys, args with
      | Some (TLit TUnit), _ ->
        Format.pp_print_string ppf
          (match s with "===" | "<=" | ">=" -> "true" | _ -> "false")
      | Some (TLit TRat), [a; b] ->
        Format.fprintf ppf "(R.compareRat(%a, %a) %s 0)" fe a fe b s
      | Some (TLit TDate), [a; b] ->
        Format.fprintf ppf "(R.compareDate(%a, %a) %s 0)" fe a fe b s
      | _, [a; b] -> Format.fprintf ppf "(%a %s %a)" fe a s fe b
      | _ -> assert false
    in
    let cmp name s =
      match args with
      | [_; _; _] -> call ("R." ^ name) args
      | _ -> cmp_native s args
    in
    match op, args with
    | Not, [a] -> Format.fprintf ppf "(!%a)" fe a
    | And, _ -> bin "&&" args
    | Or, _ -> bin "||" args
    | Xor, _ -> bin "!==" args
    | (Minus_int | Minus_mon), [a] -> Format.fprintf ppf "(-%a)" fe a
    | Minus_rat, _ -> call "R.negRat" args
    | Minus_dur, _ -> call "R.negDur" args
    | ToInt_rat, _ -> call "R.integerOfDecimal" args
    | ToInt_mon, _ -> call "R.integerOfMoney" args
    | ToRat_int, _ -> call "R.decimalOfInteger" args
    | ToRat_mon, _ -> call "R.decimalOfMoney" args
    | ToMoney_rat, _ -> call "R.moneyOfDecimal" args
    | ToMoney_int, _ -> call "R.moneyOfInteger" args
    | Round_mon, _ -> call "R.roundMoney" args
    | Round_rat, _ -> call "R.roundDecimal" args
    | (Add_int_int | Add_mon_mon), _ -> bin "+" args
    | (Sub_int_int | Sub_mon_mon), _ -> bin "-" args
    | (Mult_int_int | Mult_mon_int), _ -> bin "*" args
    | Add_rat_rat, _ -> call "R.addRat" args
    | Sub_rat_rat, _ -> call "R.subRat" args
    | Mult_rat_rat, _ -> call "R.mulRat" args
    | Mult_mon_rat, _ -> call "R.multMonRat" args
    | Mult_dur_int, _ -> call "R.multDurInt" args
    | Add_dur_dur, _ -> call "R.addDurDur" args
    | Sub_dur_dur, _ -> call "R.subDurDur" args
    | Sub_dat_dat, _ -> call "R.subDatDat" args
    | Add_dat_dur r, _ ->
      Format.fprintf ppf "R.addDatDur(%s, %a)" (rounding r) (pp_list fe) args
    | Sub_dat_dur r, _ ->
      Format.fprintf ppf "R.subDatDur(%s, %a)" (rounding r) (pp_list fe) args
    | Div_int_int, _ -> call "R.divIntInt" args
    | Div_rat_rat, _ -> call "R.divRatRat" args
    | Div_mon_mon, _ -> call "R.divMonMon" args
    | Div_mon_rat, _ -> call "R.divMonRat" args
    | Div_mon_int, _ -> call "R.divMonInt" args
    | Div_dur_dur, _ -> call "R.divDurDur" args
    | Eq, _ -> cmp "eq" "==="
    | Lt, _ -> cmp "lt" "<"
    | Lte, _ -> cmp "lte" "<="
    | Gt, _ -> cmp "gt" ">"
    | Gte, _ -> cmp "gte" ">="
    | Concat, _ -> call "R.concat" args
    | Length, _ -> call "R.length" args
    | Map, _ -> call "R.map" args
    | Map2, _ -> call "R.map2" args
    | Filter, _ -> call "R.filter" args
    | Find, _ -> call "R.find" args
    | Reduce, _ -> call "R.reduce" args
    | Fold, _ -> call "R.fold" args
    | Sort `Asc, _ -> call "R.sortAsc" args
    | Sort `Desc, _ -> call "R.sortDesc" args
    | HandleExceptions, _ -> call "R.handleExceptions" args
    | ArrayAccess n, [a] -> Format.fprintf ppf "%a[%d]" fe a n
    | ConstructorCheck (enum, cons), [a] ->
      let tag =
        if is_option enum then
          if EnumConstructor.equal cons ConstantNames.none_constr then "Absent"
          else "Present"
        else Format.asprintf "%a" EnumConstructor.format cons
      in
      Format.fprintf ppf "(%a.tag === %s)" fe a (js_string tag)
    | (Tag _ | DebugPrint _ | ToClosureEnv | FromClosureEnv), [a] -> fe ppf a
    | ValueFromJson ((TAbstract t, _), json), [p; _] ->
      (* A value of an external type, written as JSON (in the source, or by
         --autotest): its module decodes it. *)
      Format.fprintf ppf "%a(%a, %s)" (format_from_json ctx) t fe p
        (js_string json)
    | ValueFromJson _, _ ->
      Message.error
        "The TypeScript backend reads JSON values of external types only"
    | _ ->
      Message.error ~internal:true "TypeScript backend: unexpected operator %a"
        (Print.operator ~debug:true)
        op)

(* {1 Statements}

   Catala local variables have function scope (they may be defined in both
   branches of a conditional and used after it), so every variable of a
   function is declared once at its top and statements only assign. *)

let collect_locals (b : block) : (VarName.t * typ) list =
  let seen = ref VarName.Map.empty in
  let order = ref [] in
  let add v t =
    if not (VarName.Map.mem v !seen) then (
      seen := VarName.Map.add v t !seen;
      order := v :: !order)
  in
  let rec block b = List.iter stmt b
  and stmt (s, pos) =
    match s with
    | SLocalDecl { name; typ }
    | SLocalInit { name; typ; _ }
    | SLocalDef { name; typ; _ } -> (
      match Mark.remove typ with
      | TLit TUnit -> ()
      | _ -> add (Mark.remove name) typ)
    | SInnerFuncDef { name; func } ->
      add (Mark.remove name)
        (TArrow (List.map snd func.func_params, func.func_return_typ), pos)
    | SIfThenElse { then_block; else_block; _ } ->
      block then_block;
      block else_block
    | SSwitch { switch_cases; _ } ->
      List.iter
        (fun c ->
          (match Mark.remove c.payload_var_typ with
          | TLit TUnit -> ()
          | _ -> add c.payload_var_name c.payload_var_typ);
          block c.case_block)
        switch_cases
    | SFatalError _ | SReturn _ | SSpecialOp _ | SBeginTrace _ | SEndTrace _ ->
      ()
  in
  block b;
  List.rev_map (fun v -> v, VarName.Map.find v !seen) !order

let format_error_kind ppf (err : Runtime.error) =
  match err with
  | DateError msg -> Format.fprintf ppf "\"DateError\", %s" (js_string msg)
  | e -> Format.fprintf ppf "%s" (js_string (Runtime.error_to_string e))

let rec format_stmt ctx ppf ((s, pos) : stmt Mark.pos) : unit =
  let fe = format_expr ctx in
  match s with
  | SInnerFuncDef { name; func } ->
    Format.fprintf ppf "@,%a = %a;" VarName.format (Mark.remove name)
      (format_arrow ctx) func
  | SLocalDecl _ -> ()
  | SLocalDef { expr; typ = TLit TUnit, _; _ }
  | SLocalInit { expr; typ = TLit TUnit, _; _ } ->
    Format.fprintf ppf "@,%a;" fe expr
  | SLocalDef { name; expr; _ } | SLocalInit { name; expr; _ } ->
    Format.fprintf ppf "@,%a = %a;" VarName.format (Mark.remove name) fe expr
  | SFatalError { pos_expr; error } -> (
    let note =
      Pos.get_attr pos (function ErrorMessage m -> Some m | _ -> None)
    in
    match error, note with
    | DateError _, _ | _, None ->
      Format.fprintf ppf "@,R.error(%a, %a);" format_error_kind error fe
        pos_expr
    | _, Some m ->
      Format.fprintf ppf "@,R.error(%a, %a, %s);" format_error_kind error fe
        pos_expr (js_string m))
  | SIfThenElse { if_expr; then_block; else_block } -> (
    Format.fprintf ppf "@,@[<v 2>if (%a) {%a@]@,}" fe if_expr (format_block ctx)
      then_block;
    (* An else branch that only "returns" unit means "carry on": assertions
       compile to [if failed then error else return ()]. *)
    match else_block with
    | []
    | [(SReturn (ELit LUnit, _), _)]
    | [(SLocalDef { expr = ELit LUnit, _; _ }, _)] ->
      ()
    | _ ->
      Format.fprintf ppf "@[<v 2> else {%a@]@,}" (format_block ctx) else_block)
  | SSwitch { switch_var; enum_name; switch_cases; _ } ->
    let tags =
      if is_option enum_name then ["Absent"; "Present"]
      else
        List.map
          (fun (c, _) -> Format.asprintf "%a" EnumConstructor.format c)
          (EnumConstructor.Map.bindings
             (EnumName.Map.find enum_name ctx.decl_ctx.ctx_enums))
    in
    List.iteri
      (fun i (case, tag) ->
        Format.fprintf ppf "@,@[<v 2>%sif (%a.tag === %s) {"
          (if i = 0 then "" else "else ")
          VarName.format switch_var (js_string tag);
        (match Mark.remove case.payload_var_typ with
        | TLit TUnit -> ()
        | _ ->
          Format.fprintf ppf "@,%a = %a.value;" VarName.format
            case.payload_var_name VarName.format switch_var);
        Format.fprintf ppf "%a@]@,}" (format_block ctx) case.case_block)
      (List.combine switch_cases tags)
  | SReturn e -> Format.fprintf ppf "@,return %a;" fe e
  | SBeginTrace t ->
    Format.fprintf ppf "@,R.beginTrace(%s);" (js_string (trace_head t))
  | SEndTrace { ret_var = None } -> Format.fprintf ppf "@,R.endTrace();"
  | SEndTrace { ret_var = Some v } -> (
    match VarName.Map.find_opt v !var_types with
    | Some t ->
      Format.fprintf ppf "@,R.endTrace(%a(%a));" (format_json ctx) t
        VarName.format v
    | None ->
      (* Variables of type unit are not declared *)
      Format.fprintf ppf "@,R.endTrace(\"{}\");")
  | SSpecialOp _ -> .

and format_block ctx ppf (b : block) = List.iter (format_stmt ctx ppf) b

and format_locals ctx ppf (b : block) =
  (* Distinct variables may print with the same name when their scopes do not
     overlap; they then share one declaration, typed [any] if they differ. *)
  let by_name = Hashtbl.create 17 in
  let order = ref [] in
  List.iter
    (fun (v, t) ->
      let name = Format.asprintf "%a" VarName.format v in
      let ty = Format.asprintf "%a" (format_typ ctx) t in
      match Hashtbl.find_opt by_name name with
      | None ->
        Hashtbl.add by_name name ty;
        order := name :: !order
      | Some ty' when ty' = ty -> ()
      | Some _ -> Hashtbl.replace by_name name "any")
    (collect_locals b);
  List.iter (fun (v, t) -> add_var_type v t) (collect_locals b);
  List.iter
    (fun name ->
      Format.fprintf ppf "@,let %s!: %s;" name (Hashtbl.find by_name name))
    (List.rev !order)

and format_params ctx ppf params =
  List.iter (fun (v, t) -> add_var_type (Mark.remove v) t) params;
  pp_list
    (fun ppf (v, t) ->
      Format.fprintf ppf "%a: %a" VarName.format (Mark.remove v)
        (format_typ ctx) t)
    ppf params

and format_arrow ctx ppf (f : func) =
  Format.fprintf ppf "@[<v 2>(%a): %a => {%a%a@]@,}" (format_params ctx)
    f.func_params (format_typ ctx) f.func_return_typ (format_locals ctx)
    f.func_body (format_block ctx) f.func_body

(* {1 Declarations} *)

let format_decls (type_ordering : TypeIdent.t list) ppf ctx =
  let in_ordering s =
    List.exists
      (function TypeIdent.Struct s' -> StructName.equal s s' | _ -> false)
      type_ordering
  in
  let scope_structs =
    List.map
      (fun (s, _) -> TypeIdent.Struct s)
      (StructName.Map.bindings
         (StructName.Map.filter
            (fun s _ -> not (in_ordering s))
            ctx.decl_ctx.ctx_structs))
  in
  List.iter
    (function
      | TypeIdent.Struct s when StructName.path s = [] ->
        let fields =
          StructField.Map.bindings
            (StructName.Map.find s ctx.decl_ctx.ctx_structs)
        in
        Format.fprintf ppf "@,@[<v 2>export interface %a {%a@]@,}@,"
          StructName.format s
          (fun ppf ->
            List.iter (fun (f, t) ->
                Format.fprintf ppf "@,readonly %a: %a;" StructField.format f
                  (format_typ ctx) t))
          fields;
        if tracing () then
          Format.fprintf ppf
            "@[<v 2>export const %a = R.J.struct(() => [%a@]@,]);@,"
            (format_json_name (module StructName) ctx)
            s
            (fun ppf ->
              List.iter (fun (f, t) ->
                  Format.fprintf ppf "@,[%s, %s, %a],"
                    (js_string (Format.asprintf "%a" StructField.format f))
                    (js_string
                       (Format.asprintf "%a" StructField.format_original f))
                    (format_json ctx) t))
            fields
      | TypeIdent.Enum e when EnumName.path e = [] && not (is_option e) ->
        let conss =
          EnumConstructor.Map.bindings
            (EnumName.Map.find e ctx.decl_ctx.ctx_enums)
        in
        let tag c = js_string (Format.asprintf "%a" EnumConstructor.format c) in
        Format.fprintf ppf "@,@[<v 2>export type %a =%a;@]@," EnumName.format e
          (fun ppf ->
            List.iter (fun (c, t) ->
                Format.fprintf ppf "@,| R.Enum<%s, %a>" (tag c) (format_typ ctx)
                  t))
          conss;
        Format.fprintf ppf "@[<v 2>export const %a = {%a@]@,} as const@,"
          EnumName.format e
          (fun ppf ->
            List.iteri (fun i (c, t) ->
                Format.fprintf ppf "@,%a: (v: %a): %a => R.inj(%s, v, %d),"
                  EnumConstructor.format c (format_typ ctx) t EnumName.format e
                  (tag c) i))
          conss;
        if tracing () then
          Format.fprintf ppf
            "@[<v 2>export const %a = R.J.enum(() => ({%a@]@,}));@,"
            (format_json_name (module EnumName) ctx)
            e
            (fun ppf ->
              List.iter (fun (c, t) ->
                  Format.fprintf ppf "@,%s: [%s, %a]," (tag c)
                    (js_string
                       (Format.asprintf "%a" EnumConstructor.format_original c))
                    (fun ppf -> function
                      | TLit TUnit, _ -> Format.pp_print_string ppf "null"
                      | t -> format_json ctx ppf t)
                    t))
            conss
      | TypeIdent.Abstract t when AbstractType.path t = [] ->
        Format.fprintf ppf "@,export type %a = unknown@," AbstractType.format t;
        if Global.options.gen_external then
          Format.fprintf ppf
            "@,\
             /** Decodes a value of %a written as JSON (test results, #[json = \
             ...] literals). */@,\
             @[<v 2>export function %aFromJson(pos: R.SourcePosition, json: \
             string): %a {@,\
             return R.error(\"Impossible\", pos, \"TODO: decode \" + json);@]@,\
             }@,"
            AbstractType.format t AbstractType.format t AbstractType.format t
      | _ -> ())
    (type_ordering @ scope_structs)

let format_code_item ctx ppf = function
  | SVar { var; expr; typ; _ } ->
    add_var_type var typ;
    Format.fprintf ppf "@,export const %a: %a = %a;@," VarName.format var
      (format_typ ctx) typ (format_expr ctx) expr
  | SScope { scope_body_var_defs = Some _; _ } ->
    Message.error ~internal:true "Unexpected split scope variable definitions."
  | SFunc { var; func; _ }
  | SScope { scope_body_var = var; scope_body_func = func; _ } ->
    Format.fprintf ppf "@,@[<v 2>export function %a(%a): %a {%a%a@]@,}@,"
      FuncName.format var (format_params ctx) func.func_params (format_typ ctx)
      func.func_return_typ (format_locals ctx) func.func_body (format_block ctx)
      func.func_body

let format_tests ctx ppf (p : program) =
  let _closures, tests = p.tests in
  Format.fprintf ppf
    "@,\
     /** Test scopes: each returns the scope's output. */@,\
     @[<v 2>export const __tests: Record<string, () => unknown> = {";
  List.iter
    (fun (name, var, block) ->
      let begin_trace ppf () =
        if tracing () then
          Format.fprintf ppf "@,R.beginTrace(%s);"
            (js_string
               (trace_head (ScopeCall name, Mark.get (ScopeName.get_info name))))
      in
      let end_trace ppf () =
        if tracing () then
          match VarName.Map.find_opt var !var_types with
          | Some t ->
            Format.fprintf ppf "@,R.endTrace(%a(%a));" (format_json ctx) t
              VarName.format var
          | None -> Format.fprintf ppf "@,R.endTrace();"
      in
      Format.fprintf ppf "@,@[<v 2>%s: () => {%a%a%a%a@,return %a;@]@,},"
        (js_string (ScopeName.original_base name))
        (format_locals ctx) block begin_trace () (format_block ctx) block
        end_trace () VarName.format var)
    tests;
  Format.fprintf ppf "@]@,}@,"

let default_runtime_module = "@catala-lang/catala-runtime"

let format_program
    ?(runtime_module = default_runtime_module)
    ?(import_ext = ".js")
    ppf
    (p : program)
    type_ordering =
  Hashtbl.reset positions;
  positions_order := [];
  var_types := VarName.Map.empty;
  let body = Buffer.create 4096 in
  let bppf = Format.formatter_of_buffer body in
  Format.pp_set_geometry bppf ~max_indent:999_990 ~margin:1_000_000;
  Format.pp_open_vbox bppf 0;
  format_decls type_ordering bppf p.ctx;
  List.iter (format_code_item p.ctx bppf) p.code_items;
  format_tests p.ctx bppf p;
  Format.pp_close_box bppf ();
  Format.pp_print_flush bppf ();
  if Global.options.gen_external then
    Format.fprintf ppf
      "// Template implementation of an external Catala module: replace each@\n\
       // R.error(\"Impossible\", ...) with the implementation, define each@\n\
       // external type (declared [unknown] here), and rename the file to \
       remove@\n\
       // the \".template\" suffix. Other modules import it as ./<Module>.@\n"
  else
    Format.fprintf ppf
      "// This file has been generated by the Catala compiler, do not edit!@\n";
  Format.fprintf ppf
    "/* eslint-disable */@\n\
     // @@ts-nocheck is not used: the generated code is type checked.@\n\
     @\n\
     import * as R from %s@\n"
    (js_string runtime_module);
  List.iter
    (fun (m, _) ->
      Format.fprintf ppf "import * as %a from \"./%s%s\"@\n" VarName.format
        (ModuleName.Map.find m p.ctx.modules)
        (ModuleName.to_string (ModuleName.normalise m))
        import_ext)
    (Program.modules_to_list ~trim_stdlib:false p.ctx.decl_ctx.ctx_modules);
  Format.fprintf ppf "@\n";
  List.iteri
    (fun i lit -> Format.fprintf ppf "const $P%d = %s@\n" i lit)
    (List.rev !positions_order);
  Format.pp_print_string ppf (Buffer.contents body);
  Format.fprintf ppf "@\n";
  Format.pp_print_flush ppf ()
