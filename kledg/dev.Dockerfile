# Development image for the Kledg TypeScript backend experiment.
# Holds OCaml and Catala's build dependencies; the source tree is mounted
# at /src at run time so edits on the host rebuild incrementally.
FROM ocaml/opam:debian-12-ocaml-5.3
USER root
RUN apt-get update && apt-get install -y --no-install-recommends \
      libgmp-dev pkg-config ninja-build python3 nodejs npm m4 \
    && rm -rf /var/lib/apt/lists/*
USER opam
WORKDIR /home/opam/deps
COPY --chown=opam:opam catala.opam dates_calc.opam ./
RUN opam repository set-url default https://opam.ocaml.org && opam update -y && opam install -y --deps-only ./catala.opam ./dates_calc.opam && opam clean
WORKDIR /src
