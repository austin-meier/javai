const std = @import("std");
const tir = @import("tir.zig");

const Allocator = std.mem.Allocator;
const Nullness = tir.Nullness;

pub const Finding = struct {
    span: tir.Span,
    message: []const u8,
};

const Fact = enum {
    unknown,
    non_null,
    nullable,

    fn join(a: Fact, b: Fact) Fact {
        if (a == b) return a;
        if (a == .nullable or b == .nullable) return .nullable;
        return .unknown;
    }

    fn of(nullness: Nullness) Fact {
        return switch (nullness) {
            .unspecified => .unknown,
            .nullable => .nullable,
            .non_null => .non_null,
        };
    }
};

const FieldFact = struct {
    field: tir.FieldId,
    fact: Fact,
};

const State = struct {
    live: bool,
    locals: []Fact,
    fields: []const FieldFact,

    fn clone(state: State, arena: Allocator) Allocator.Error!State {
        return .{ .live = state.live, .locals = try arena.dupe(Fact, state.locals), .fields = state.fields };
    }

    fn fieldFact(state: State, field: tir.FieldId) ?Fact {
        for (state.fields) |entry| if (entry.field == field) return entry.fact;
        return null;
    }

    fn eql(a: State, b: State) bool {
        if (a.live != b.live or !std.mem.eql(Fact, a.locals, b.locals) or a.fields.len != b.fields.len) return false;
        for (a.fields) |entry| if (b.fieldFact(entry.field) != entry.fact) return false;
        return true;
    }
};

const Branches = struct {
    when_true: State,
    when_false: State,
};

const Jumps = struct {
    breaks: ?State = null,
    continues: ?State = null,
};

pub fn analyze(arena: Allocator, program: tir.Program, method: tir.Method, code: tir.Code, marked: bool) Allocator.Error![]const Finding {
    var analyzer: Analyzer = .{
        .arena = arena,
        .program = program,
        .method = method,
        .marked = marked,
        .instance = method.kind != .static,
        .jumps = try arena.alloc(Jumps, code.target_count),
    };
    for (analyzer.jumps) |*slot| slot.* = .{};
    const locals = try arena.alloc(Fact, code.locals.len);
    @memset(locals, .unknown);
    if (analyzer.instance and locals.len > 0) locals[0] = .non_null;
    const first_param = code.param_count - @min(code.param_count, method.params.len);
    const declared_start = if (method.kind == .constructor) first_param else @intFromBool(analyzer.instance);
    for (method.param_nullness, 0..) |nullness, index| {
        const local = declared_start + index;
        if (local < locals.len and local < code.param_count) locals[local] = Fact.of(nullness);
    }
    _ = try analyzer.statements(code.statements, .{ .live = true, .locals = locals, .fields = &.{} });
    return analyzer.findings.items;
}

const Analyzer = struct {
    arena: Allocator,
    program: tir.Program,
    method: tir.Method,
    marked: bool,
    instance: bool,
    jumps: []Jumps,
    findings: std.ArrayList(Finding) = .empty,
    quiet: u32 = 0,

    fn report(a: *Analyzer, span: tir.Span, comptime format: []const u8, args: anytype) Allocator.Error!void {
        if (a.quiet > 0) return;
        for (a.findings.items) |existing| if (existing.span.start == span.start and existing.span.end == span.end) return;
        try a.findings.append(a.arena, .{ .span = span, .message = try std.fmt.allocPrint(a.arena, format, args) });
    }

    fn dead(a: *Analyzer, state: State) Allocator.Error!State {
        var result = try state.clone(a.arena);
        result.live = false;
        return result;
    }

    fn join(a: *Analyzer, first: State, second: State) Allocator.Error!State {
        if (!first.live) return second;
        if (!second.live) return first;
        const locals = try a.arena.alloc(Fact, first.locals.len);
        for (locals, first.locals, second.locals) |*slot, x, y| slot.* = x.join(y);
        var fields: std.ArrayList(FieldFact) = .empty;
        for (first.fields) |entry| {
            const other = second.fieldFact(entry.field) orelse continue;
            try fields.append(a.arena, .{ .field = entry.field, .fact = entry.fact.join(other) });
        }
        return .{ .live = true, .locals = locals, .fields = fields.items };
    }

    fn joinInto(a: *Analyzer, slot: *?State, state: State) Allocator.Error!void {
        if (!state.live) return;
        slot.* = if (slot.*) |existing| try a.join(existing, state) else state;
    }

    fn withLocal(a: *Analyzer, state: State, local: tir.LocalId, fact: Fact) Allocator.Error!State {
        var result = try state.clone(a.arena);
        result.locals[local] = fact;
        return result;
    }

    fn withField(a: *Analyzer, state: State, field: tir.FieldId, fact: Fact) Allocator.Error!State {
        var fields: std.ArrayList(FieldFact) = .empty;
        for (state.fields) |entry| if (entry.field != field) try fields.append(a.arena, entry);
        try fields.append(a.arena, .{ .field = field, .fact = fact });
        return .{ .live = state.live, .locals = state.locals, .fields = fields.items };
    }

    fn statements(a: *Analyzer, list: []const tir.Stmt, start: State) Allocator.Error!State {
        var state = start;
        for (list) |*each| state = try a.statement(each, state);
        return state;
    }

    fn statement(a: *Analyzer, stmt: *const tir.Stmt, start: State) Allocator.Error!State {
        var state = start;
        switch (stmt.*) {
            .expr => |value| _ = try a.expr(value, &state),
            .local => |init| {
                const value = init.value orelse return state;
                const fact = try a.expr(value, &state);
                return a.withLocal(state, init.local, fact);
            },
            .block => |list| return a.statements(list, state),
            .@"if" => |branch| {
                const branches = try a.condition(branch.condition, state);
                const then = try a.statement(branch.then, branches.when_true);
                const otherwise = if (branch.otherwise) |other| try a.statement(other, branches.when_false) else branches.when_false;
                return a.join(then, otherwise);
            },
            .loop => |loop| return a.loopStatement(loop, state),
            .labeled => |labeled| {
                const after = try a.statement(labeled.body, state);
                var exit: ?State = null;
                try a.joinInto(&exit, after);
                if (a.jumps[labeled.target].breaks) |breaks| try a.joinInto(&exit, breaks);
                return exit orelse a.dead(state);
            },
            .@"break" => |target| {
                try a.joinInto(&a.jumps[target].breaks, state);
                return a.dead(state);
            },
            .@"continue" => |target| {
                try a.joinInto(&a.jumps[target].continues, state);
                return a.dead(state);
            },
            .@"return" => |value| {
                if (value) |returned| {
                    const fact = try a.expr(returned, &state);
                    if (fact == .nullable and a.method.return_nullness == .non_null) {
                        try a.report(returned.span, "returning {s} from {s}(), which is declared non-null", .{ try a.maybeNullClause(returned), a.method.name });
                    }
                }
                return a.dead(state);
            },
            .throw => |value| {
                const fact = try a.expr(value, &state);
                if (fact == .nullable) try a.report(value.span, "throwing {s}", .{try a.maybeNull(value)});
                return a.dead(state);
            },
            .@"try" => |try_statement| {
                const body = try a.statements(try_statement.body, state);
                const anywhere = try a.join(state, body);
                var after: ?State = null;
                try a.joinInto(&after, body);
                for (try_statement.catches) |catch_clause| {
                    const entry = try a.withLocal(try anywhere.clone(a.arena), catch_clause.local, .non_null);
                    try a.joinInto(&after, try a.statements(catch_clause.body, entry));
                }
                const joined = after orelse try a.dead(state);
                if (try_statement.finally) |finally| return a.statements(finally, joined);
                return joined;
            },
            .@"switch" => |switch_statement| return a.switchStatement(&switch_statement, state),
            .yield => |yield| {
                _ = try a.expr(yield.value, &state);
                try a.joinInto(&a.jumps[yield.target].breaks, state);
                return a.dead(state);
            },
        }
        return state;
    }

    fn loopStatement(a: *Analyzer, loop: tir.Loop, start: State) Allocator.Error!State {
        const entry = try a.statements(loop.init, start);
        var head = entry;
        a.quiet += 1;
        var round: usize = 0;
        while (round < 4) : (round += 1) {
            a.jumps[loop.target] = .{};
            const next = try a.loopBody(loop, head);
            const widened = try a.join(entry, next.back);
            if (widened.eql(head)) break;
            head = widened;
        }
        a.quiet -= 1;
        a.jumps[loop.target] = .{};
        const final = try a.loopBody(loop, head);
        var exit: ?State = null;
        try a.joinInto(&exit, final.exit);
        if (a.jumps[loop.target].breaks) |breaks| try a.joinInto(&exit, breaks);
        return exit orelse a.dead(head);
    }

    fn loopBody(a: *Analyzer, loop: tir.Loop, head: State) Allocator.Error!struct { back: State, exit: State } {
        var body_entry = head;
        var exit = try a.dead(head);
        if (loop.test_first) {
            if (loop.condition) |test_expr| {
                const branches = try a.condition(test_expr, head);
                body_entry = branches.when_true;
                exit = branches.when_false;
            }
        }
        var after = try a.statement(loop.body, body_entry);
        if (a.jumps[loop.target].continues) |continues| after = try a.join(after, continues);
        for (loop.update) |update| _ = try a.expr(update, &after);
        if (!loop.test_first) {
            if (loop.condition) |test_expr| {
                const branches = try a.condition(test_expr, after);
                return .{ .back = branches.when_true, .exit = branches.when_false };
            }
        }
        return .{ .back = after, .exit = exit };
    }

    fn switchStatement(a: *Analyzer, switch_statement: *const tir.Switch, start: State) Allocator.Error!State {
        var state = start;
        const selected = try a.expr(switch_statement.selector, &state);
        if (switch_statement.subject) |subject| state = try a.withLocal(state, subject, selected);
        a.jumps[switch_statement.target] = .{};
        var exit: ?State = null;
        var has_default = false;
        var fallthrough = try a.dead(state);
        for (switch_statement.cases) |case| {
            var entry = try a.join(state, fallthrough);
            for (case.labels) |label| switch (label) {
                .default => has_default = true,
                .type_test => |test_label| if (test_label.binding) |binding| {
                    entry = try a.withLocal(entry, binding, .non_null);
                },
                .matches => |test_expr| {
                    entry = (try a.condition(test_expr, entry)).when_true;
                },
                else => {},
            };
            if (case.guard) |guard| entry = (try a.condition(guard, entry)).when_true;
            const after = try a.statements(case.body, entry);
            if (case.arrow) {
                try a.joinInto(&exit, after);
                fallthrough = try a.dead(state);
            } else fallthrough = after;
        }
        try a.joinInto(&exit, fallthrough);
        if (!has_default and !switch_statement.exhaustive) try a.joinInto(&exit, state);
        if (a.jumps[switch_statement.target].breaks) |breaks| try a.joinInto(&exit, breaks);
        return exit orelse a.dead(state);
    }

    fn condition(a: *Analyzer, value: *const tir.Expr, start: State) Allocator.Error!Branches {
        switch (value.kind) {
            .unary => |unary| if (unary.op == .not) {
                const inner = try a.condition(unary.operand, start);
                return .{ .when_true = inner.when_false, .when_false = inner.when_true };
            },
            .logical => |logical| {
                const left = try a.condition(logical.lhs, start);
                if (logical.op == .@"and") {
                    const right = try a.condition(logical.rhs, left.when_true);
                    return .{ .when_true = right.when_true, .when_false = try a.join(left.when_false, right.when_false) };
                }
                const right = try a.condition(logical.rhs, left.when_false);
                return .{ .when_true = try a.join(left.when_true, right.when_true), .when_false = right.when_false };
            },
            .binary => |binary| if (binary.op == .equal or binary.op == .not_equal) {
                const subject = if (isNull(binary.rhs)) binary.lhs else if (isNull(binary.lhs)) binary.rhs else null;
                if (subject) |tested| {
                    var state = start;
                    _ = try a.expr(tested, &state);
                    const is_null = try a.refine(state, tested, .nullable);
                    const not_null = try a.refine(state, tested, .non_null);
                    return if (binary.op == .equal) .{ .when_true = is_null, .when_false = not_null } else .{ .when_true = not_null, .when_false = is_null };
                }
            },
            .instanceof => |test_expr| {
                var state = start;
                _ = try a.expr(test_expr.operand, &state);
                var narrowed = try a.refine(state, test_expr.operand, .non_null);
                if (test_expr.binding) |binding| narrowed = try a.withLocal(narrowed, binding, .non_null);
                return .{ .when_true = narrowed, .when_false = state };
            },
            .constant => |constant| if (constant == .boolean) {
                const unreachable_state = try a.dead(start);
                return if (constant.boolean) .{ .when_true = start, .when_false = unreachable_state } else .{ .when_true = unreachable_state, .when_false = start };
            },
            else => {},
        }
        var state = start;
        _ = try a.expr(value, &state);
        return .{ .when_true = state, .when_false = state };
    }

    fn refine(a: *Analyzer, state: State, tested: *const tir.Expr, fact: Fact) Allocator.Error!State {
        return switch (tested.kind) {
            .local => |local| a.withLocal(state, local, fact),
            .field => |access| if (a.isThis(access.object)) a.withField(state, access.field, fact) else state,
            else => state,
        };
    }

    fn isThis(a: *const Analyzer, value: *const tir.Expr) bool {
        return a.instance and value.kind == .local and value.kind.local == 0;
    }

    fn dereference(a: *Analyzer, object: *const tir.Expr, state: *State) Allocator.Error!void {
        const fact = try a.expr(object, state);
        if (fact == .nullable) try a.report(object.span, "dereferencing {s}", .{try a.maybeNull(object)});
        state.* = try a.refine(state.*, object, .non_null);
    }

    fn arguments(a: *Analyzer, method_id: tir.MethodId, values: []const *const tir.Expr, state: *State) Allocator.Error!void {
        const method = a.program.methods[method_id];
        const offset = values.len - @min(values.len, method.param_nullness.len);
        for (values, 0..) |value, index| {
            const fact = try a.expr(value, state);
            if (index < offset or fact != .nullable) continue;
            if (method.param_nullness[index - offset] != .non_null) continue;
            const name = if (method.kind == .constructor) a.program.classes[method.owner].name else method.name;
            try a.report(value.span, "passing {s} as non-null parameter {d} of {s}()", .{ try a.maybeNullClause(value), index - offset + 1, name });
        }
    }

    fn expr(a: *Analyzer, value: *const tir.Expr, state: *State) Allocator.Error!Fact {
        if (value.type.isPrimitive()) {
            _ = try a.walk(value, state);
            return .non_null;
        }
        return a.walk(value, state);
    }

    fn walk(a: *Analyzer, value: *const tir.Expr, state: *State) Allocator.Error!Fact {
        switch (value.kind) {
            .constant => |constant| return if (constant != .null) .non_null else if (a.marked) .nullable else .unknown,
            .local => |local| return state.locals[local],
            .static_field => |field| return Fact.of(a.program.fields[field].nullness),
            .field => |access| {
                if (a.isThis(access.object)) {
                    if (state.fieldFact(access.field)) |fact| return fact;
                } else try a.dereference(access.object, state);
                return Fact.of(a.program.fields[access.field].nullness);
            },
            .index => |index| {
                try a.dereference(index.array, state);
                _ = try a.expr(index.index, state);
                return .unknown;
            },
            .array_length => |array| {
                try a.dereference(array, state);
                return .non_null;
            },
            .convert, .unary => {
                const operand = if (value.kind == .convert) value.kind.convert else value.kind.unary.operand;
                _ = try a.expr(operand, state);
                return .non_null;
            },
            .binary => |binary| {
                _ = try a.expr(binary.lhs, state);
                _ = try a.expr(binary.rhs, state);
                return .non_null;
            },
            .logical, .instanceof => {
                const branches = try a.condition(value, state.*);
                state.* = try a.join(branches.when_true, branches.when_false);
                return .non_null;
            },
            .concat => |parts| {
                for (parts) |part| _ = try a.expr(part, state);
                return .non_null;
            },
            .conditional => |conditional| {
                const branches = try a.condition(conditional.condition, state.*);
                var then_state = branches.when_true;
                var otherwise_state = branches.when_false;
                const then = try a.expr(conditional.then, &then_state);
                const otherwise = try a.expr(conditional.otherwise, &otherwise_state);
                state.* = try a.join(then_state, otherwise_state);
                if (!then_state.live) return otherwise;
                if (!otherwise_state.live) return then;
                return then.join(otherwise);
            },
            .assign => |assign| {
                const fact = try a.expr(assign.value, state);
                try a.assignTarget(assign.target, fact, assign.value, state);
                return fact;
            },
            .compound_assign => |compound| {
                try a.targetObject(compound.target, state);
                _ = try a.expr(compound.value, state);
                return .non_null;
            },
            .increment => |increment| {
                try a.targetObject(increment.target, state);
                return .non_null;
            },
            .call => |invocation| {
                if (invocation.receiver) |receiver| {
                    if (a.isThis(receiver)) {
                        _ = try a.expr(receiver, state);
                    } else try a.dereference(receiver, state);
                }
                try a.arguments(invocation.method, invocation.arguments, state);
                const callee = a.program.methods[invocation.method];
                if (!a.marked and a.program.classes[callee.owner].library) return .unknown;
                return Fact.of(callee.return_nullness);
            },
            .new_object => |new| {
                try a.arguments(new.constructor, new.arguments, state);
                return .non_null;
            },
            .new_array => |new| {
                for (new.lengths) |length| _ = try a.expr(length, state);
                return .non_null;
            },
            .array_literal => |elements| {
                for (elements) |element| _ = try a.expr(element, state);
                return .non_null;
            },
            .cast => |operand| return a.expr(operand, state),
            .cast_runtime => |cast| return a.expr(cast.operand, state),
            .type_arg, .class_literal, .baked => return .non_null,
            .bind => |bind| {
                const fact = try a.expr(bind.value, state);
                state.* = try a.withLocal(state.*, bind.local, fact);
                return .non_null;
            },
            .switch_value => |switch_value| {
                state.* = try a.switchStatement(switch_value, state.*);
                return .unknown;
            },
        }
    }

    fn targetObject(a: *Analyzer, target: tir.Target, state: *State) Allocator.Error!void {
        switch (target) {
            .local, .static_field => {},
            .field => |access| if (!a.isThis(access.object)) try a.dereference(access.object, state),
            .index => |index| {
                try a.dereference(index.array, state);
                _ = try a.expr(index.index, state);
            },
        }
    }

    fn assignTarget(a: *Analyzer, target: tir.Target, fact: Fact, value: *const tir.Expr, state: *State) Allocator.Error!void {
        switch (target) {
            .local => |local| state.* = try a.withLocal(state.*, local, fact),
            .static_field => |field| try a.checkFieldStore(field, fact, value),
            .field => |access| {
                try a.targetObject(target, state);
                try a.checkFieldStore(access.field, fact, value);
                if (a.isThis(access.object)) state.* = try a.withField(state.*, access.field, fact);
            },
            .index => try a.targetObject(target, state),
        }
    }

    fn checkFieldStore(a: *Analyzer, field_id: tir.FieldId, fact: Fact, value: *const tir.Expr) Allocator.Error!void {
        const field = a.program.fields[field_id];
        if (fact != .nullable or field.nullness != .non_null) return;
        try a.report(value.span, "assigning {s} to non-null field '{s}'", .{ try a.maybeNullClause(value), field.name });
    }

    fn maybeNullClause(a: *Analyzer, value: *const tir.Expr) Allocator.Error![]const u8 {
        if (isNull(value)) return "null";
        return std.fmt.allocPrint(a.arena, "{s}, which may be null,", .{try a.describe(value)});
    }

    fn maybeNull(a: *Analyzer, value: *const tir.Expr) Allocator.Error![]const u8 {
        if (isNull(value)) return "null";
        return std.fmt.allocPrint(a.arena, "{s}, which may be null", .{try a.describe(value)});
    }

    fn describe(a: *Analyzer, value: *const tir.Expr) Allocator.Error![]const u8 {
        return switch (value.kind) {
            .constant => |constant| if (constant == .null) "null" else "this value",
            .local => |local| std.fmt.allocPrint(a.arena, "'{s}'", .{a.localName(local)}),
            .field => |access| std.fmt.allocPrint(a.arena, "'{s}'", .{a.program.fields[access.field].name}),
            .static_field => |field| std.fmt.allocPrint(a.arena, "'{s}'", .{a.program.fields[field].name}),
            .call => |invocation| std.fmt.allocPrint(a.arena, "the result of {s}()", .{a.program.methods[invocation.method].name}),
            else => "this value",
        };
    }

    fn localName(a: *Analyzer, local: tir.LocalId) []const u8 {
        const code = switch (a.method.body) {
            .code => |code| code,
            else => return "value",
        };
        return code.locals[local].name;
    }
};

fn isNull(value: *const tir.Expr) bool {
    return value.kind == .constant and value.kind.constant == .null;
}
