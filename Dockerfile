# syntax=docker/dockerfile:1
# Composed beam4pm image: the ggen-manufactured Erlang projection compiled by
# rebar3, gated in-build by the real rebar3 eunit + mix test suites, and shipped
# as a slim erlang runtime whose default CMD runs a real process-discovery demo
# (beam4pm_discovery over a seeded OCEL log). Published to
# ghcr.io/<owner>/beam4pm by the ggen-manufactured
# .github/workflows/beam4pm-container.yml (see ontology.ttl's bex:containerWorkflow
# facts) -- the same manufactured-consumption pattern as
# ghcr.io/seanchatmangpt/ggen-ecosystem.
#
# Base image tags resolved for real against Docker Hub's tag API on
# 2026-09-09 (GitHub issue #13: bumped from the prior 1.18.5-erlang-27.2.4
# pin, which was materially OLDER than the BEAM toolchain pair the M0-M6
# gate closure actually verified -- OTP 28.3.1 / Elixir 1.19.5, per
# docs/jira/v26.8.29/16-gate-closure-m0-m6.md GATE M3). hexpm/elixir and
# hexpm/erlang both list the exact tags below; multi-arch, so this builds
# natively on amd64 runners and arm64 laptops alike.
#
# SEPARATE, REAL fix in the same change (initially misdiagnosed as the
# toolchain gap above -- correction, not left standing): every
# beam4pm-container.yml run was failing `** (Spark.Error.DslError)
# [AshAi.DevTools.Tools] \`config :ash, :default_string_length_count\` is
# not set` (confirmed via runs 34426167278 and 34445189824, both amd64/
# arm64 legs, BEFORE and AFTER the toolchain bump above -- ruling out the
# toolchain as the cause). Root cause: this Dockerfile's builder stage
# never COPYed config/ at all, so config/config.exs's real
# `config :ash, default_string_length_count: :codepoints` (added when
# ash_ai 1.0.0 started requiring it) never reached the image -- `mix test`
# ran with zero config loaded. Fixed by adding `COPY config ./config`
# below, verified via a real local `docker build --target builder`.
#
# GLEAM IS DELIBERATELY EXCLUDED from this image: the hexpm base images carry
# no gleam and no clean in-image install path exists (the gleam release
# tarballs are per-arch binaries, which would need arch-conditional download
# logic here). The Gleam projection is validated in CI instead, via
# erlef/setup-beam's real `gleam-version` input in beam4pm-ci.yml.

# --- builder ------------------------------------------------------------
FROM hexpm/elixir:1.19.5-erlang-28.3.1-debian-bookworm-20260610 AS builder

ENV LANG=C.UTF-8

# rebar3 is not in the hexpm image; its release escript is pure BEAM bytecode
# (arch-independent), pinned to the same 3.24.0 the CI workflow installs.
# git is needed by hex/mix for some package operations; build-essential
# provides the C/C++ toolchain the Rust NIF link step (and RocksDB inside
# oxrocksdb-sys) needs; clang/libclang-dev/llvm-dev are required because
# oxrocksdb-sys's build.rs runs bindgen against RocksDB's C API and bindgen
# needs a real libclang shared library at build time -- the exact same
# confirmed-the-hard-way requirement ggen-ecosystem's Dockerfile documents
# for the same crate. python3 is required at `mix test` time: the real
# BeamPM.Actuation/BeamPM.ProcessGovernor Chicago test suites spawn the real
# qualification/fixtures/toy_gym_bridge.py fixture as a subprocess (a real
# collaborator, not a mock) -- confirmed the hard way by a real CI failure
# ("fixture gym bridge not found") before this line was added.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl git build-essential clang libclang-dev llvm-dev python3 \
    && rm -rf /var/lib/apt/lists/* \
    && curl -fsSL -o /usr/local/bin/rebar3 \
        https://github.com/erlang/rebar3/releases/download/3.24.0/rebar3 \
    && chmod +x /usr/local/bin/rebar3

# beam4pm's mix.exs declares {:ggen_igniter, only: [:dev, :test]} whose
# native/ggen_graph_nif crate (rustler 0.36 + oxigraph 0.5.9) compiles at
# `mix test` time -- Debian bookworm's apt rustc (1.63) is too old for
# oxigraph, so a real current stable toolchain comes from rustup. This is
# the price of keeping the FULL mix test suite as an in-image build gate
# instead of quietly shrinking the gate to prod-only compilation.
RUN curl -fsSL https://sh.rustup.rs | sh -s -- -y --default-toolchain stable --profile minimal
ENV PATH="/root/.cargo/bin:${PATH}"

WORKDIR /app
COPY rebar.config mix.exs mix.lock ontology.ttl ./
COPY config ./config
COPY src ./src
COPY lib ./lib
COPY test ./test
COPY qualification ./qualification
COPY native ./native
COPY schema ./schema
COPY scripts ./scripts

# RF1/RF2/RF3/RF4's real Chicago tests spawn these compiled Rust oracle
# binaries as subprocesses (rust4pm's own process_mining =0.6.2 function
# surface, no algorithm re-implemented). RF4 is required by the portable
# object-centric WASM differential court added with the OC discovery surface.
RUN cd native/rf1-dfg-oracle && cargo build --release \
    && cd ../rf2-conformance-oracle && cargo build --release \
    && cd ../rf3-ocel-oracle && cargo build --release \
    && cd ../rf4-oc-discovery-oracle && cargo build --release

# Build gates: the real test suites, run against real collaborators (the
# compiled projections themselves) -- a failing suite fails the image build.
# rebar3 compile populates _build/default/lib/beam4pm/ebin (the runtime
# artifacts); rebar3 eunit compiles/runs the test profile on top of it.
RUN rebar3 compile && rebar3 eunit
RUN mix local.hex --force && mix deps.get
# The full Rust4PM differential suite deliberately refuses to substitute a
# toy log for the canonical BPI 2020 International Declarations dataset.
# Materialize that exact external fixture inside the build court and verify
# both transport and decoded bytes before the suite receives it.
RUN mkdir -p /root/wasm4pm/data \
    && curl --fail --location --silent --show-error --retry 3 \
      -o /tmp/InternationalDeclarations.xes.gz \
      https://icpmconference.org/2020/wp-content/uploads/sites/4/2020/03/InternationalDeclarations.xes_.gz \
    && echo 'b527c8d06255f4312c6ce8f36f7f4110243d84fd6ca48583cd9b80896c601494  /tmp/InternationalDeclarations.xes.gz' | sha256sum --check --strict \
    && gzip -dc /tmp/InternationalDeclarations.xes.gz > /root/wasm4pm/data/InternationalDeclarations.xes \
    && echo '381e793931dbe8c393e7504ec98d66172eb9ba89802d97652c054cd61036598e  /root/wasm4pm/data/InternationalDeclarations.xes' | sha256sum --check --strict \
    && rm -f /tmp/InternationalDeclarations.xes.gz
# The real POWL/deviation/EDS suites initialize Rust4PM in setup_all, so the
# portable WASM engine must exist before the broad test gate starts.
RUN bash scripts/rust4pm_wasm_build.sh
# --exclude requires_git_root: exactly 2 of 1065 real tests (GATE
# AUTHORSHIP's "real repository tree" describe block) call `git ls-files`
# against the actual checkout root -- this .dockerignore deliberately
# excludes .git/ (measured ~500MB build-context bloat), so these 2 alone
# cannot pass here. Both still run in every other context (local `mix
# test`, beam4pm-ci.yml) where a real .git/ is present; this exclusion is
# scoped to this one RUN line, not a global test_helper.exs change.
RUN . ./scripts/env/rust4pm_reactor_env.sh && mix test --exclude requires_git_root

# Execute a separate portable checked-in-fixture court after the broad suite
# to keep an explicit WASM OCEL/RF4 proof in every image build.
RUN mix test test/beam4pm_rust4pm_ci_test.exs

# Demo module: seeds the same known OCEL log shape the generated eunit court
# uses (8 events, 3 cases keyed by attribute "case_id", two skip cases), then
# runs the real discovery pipeline end to end: traces_from_events ->
# dfg_from_traces -> conformance, printing each result.
COPY <<'DEMO_EOF' /app/demo/beam4pm_demo.erl
%% Demo driver for the composed beam4pm container image (hand-authored infra,
%% same category as the Dockerfile that embeds it -- the beam4pm_* modules it
%% drives are ggen-manufactured and never hand-edited).
-module(beam4pm_demo).
-export([run/0]).

run() ->
    Events = seed_events(),
    Traces = beam4pm_discovery:traces_from_events(Events, <<"case_id">>),
    Dfg = beam4pm_discovery:dfg_from_traces(Traces),
    io:format("beam4pm discovery demo -- seeded OCEL log: ~b events, ~b cases~n",
              [length(Events), length(Traces)]),
    io:format("traces (case_id: activity_sequence):~n"),
    lists:foreach(
        fun(T) ->
            io:format("  ~s: ~p~n",
                      [beam4pm_discovery:log_trace_case_id(T),
                       beam4pm_discovery:log_trace_activity_sequence(T)])
        end, Traces),
    io:format("directly-follows graph (~b edges):~n", [length(Dfg)]),
    lists:foreach(
        fun(E) ->
            io:format("  ~s -> ~s (x~b)~n",
                      [beam4pm_discovery:dfg_edge_source_activity(E),
                       beam4pm_discovery:dfg_edge_target_activity(E),
                       beam4pm_discovery:dfg_edge_frequency(E)])
        end, Dfg),
    io:format("conformance of each trace against the discovered DFG:~n"),
    lists:foreach(
        fun(T) ->
            R = beam4pm_discovery:conformance(Dfg, T),
            io:format("  ~s: fitness ~.2f~n",
                      [beam4pm_discovery:conformance_result_trace_id(R),
                       beam4pm_discovery:conformance_result_fitness(R)])
        end, Traces),
    ok.

seed_events() ->
    [ev(<<"e5">>, <<"c">>, <<"2026-08-29T10:02:00Z">>, #{<<"case_id">> => <<"c1">>}),
     ev(<<"e4">>, <<"b">>, <<"2026-08-29T10:01:30Z">>, #{<<"case_id">> => <<"c2">>}),
     ev(<<"e1">>, <<"a">>, <<"2026-08-29T10:00:00Z">>, #{<<"case_id">> => <<"c1">>}),
     ev(<<"e7">>, <<"x">>, <<"2026-08-29T10:04:00Z">>, #{<<"other">> => <<"v">>}),
     ev(<<"e2">>, <<"a">>, <<"2026-08-29T10:01:30Z">>, #{<<"case_id">> => <<"c2">>}),
     ev(<<"e6">>, <<"a">>, <<"2026-08-29T10:03:00Z">>, #{<<"case_id">> => <<"c3">>}),
     ev(<<"e3">>, <<"b">>, <<"2026-08-29T10:01:00Z">>, #{<<"case_id">> => <<"c1">>})].

ev(Id, Type, Time, Attributes) ->
    {ok, Ev} = beam4pm_types:new_ocel_event(
        #{event_id => Id, event_type => Type, event_time => Time,
          attributes => Attributes}),
    Ev.
DEMO_EOF
RUN erlc -o /app/_build/default/lib/beam4pm/ebin /app/demo/beam4pm_demo.erl

# --- final ---------------------------------------------------------------
FROM hexpm/erlang:29.1-debian-bookworm-20260918-slim

ENV LANG=C.UTF-8

COPY --from=builder /app/_build/default/lib/beam4pm/ebin /opt/beam4pm/ebin

# W233: unprivileged runtime user (demo reads ebin only; no writable dirs).
RUN groupadd --system --gid 10001 app \
 && useradd --system --uid 10001 --gid app --create-home --home-dir /home/app app
USER 10001:10001

CMD ["erl", "-noshell", "-pa", "/opt/beam4pm/ebin", "-eval", "beam4pm_demo:run()", "-s", "init", "stop"]
