# Run your Optuna project on multiple machines

You have a [uv](https://docs.astral.sh/uv/) project that tunes a model with
[Optuna](https://optuna.org), and you want to run it on several GPU machines:

1. Copy your project into `nodes/worker/src/`.
2. List your machines in `dockyman.yaml`.
3. Run `make build` and `make run`.

[Dockyman](https://github.com/s4hri/dockyman) builds and starts your project on every
machine over SSH. All workers share one study, stored in a database on the manager, the
machine where you run these commands.

## 1. Copy your project

`nodes/worker/src/` contains a working MNIST example. Replace it with your project:

```
nodes/worker/src/
  pyproject.toml
  uv.lock
  .python-version  optional, the Python version to use
  train.py         the script each worker runs (set in nodes/worker/compose.yaml)
  ...              the rest of your code
```

Two changes make it work across machines:

- **Use the shared study.** The workers receive its address and name as environment variables:

  ```python
  study = optuna.create_study(
      storage=os.environ["STORAGE_URL"],
      study_name=os.environ["STUDY_NAME"],
      load_if_exists=True,
      direction="maximize",
  )
  ```

- **Add the database driver:** `uv add --project nodes/worker/src psycopg2-binary`

Use the same Optuna version in your project and in `nodes/manager/Dockerfile`.

`N_TRIALS` (total for all workers) and `SEED` (different for each worker) are also set.
The example `train.py` shows how to use them, and how to retry the trials of a crashed worker.

## 2. List your machines

In `dockyman.yaml`, with one entry per GPU:

```yaml
manager_ip: 192.168.1.1
seed: 42
workers:
  - {name: w1, host: "ssh://user@192.168.1.10", gpu: 0}
  - {name: w2, host: "ssh://user@192.168.1.11", gpu: 0}
  - {name: w3, host: "ssh://user@192.168.1.11", gpu: 1}   # second GPU on the same machine
```

Then run `cp .env.example .env` and set the study name, number of trials and a database
password in `.env`.

## 3. Run

```bash
make status          # are all machines reachable?
make build           # repeat after every change; also updates uv.lock
make run             # ENTER stops everything
make run-detached    # or run in the background, and stop with make down
```

The dashboard opens automatically in your browser once it is ready. On the first run the
study list is empty until a worker has started: **refresh the page until your study
appears**.

`make dashboard` opens it again. From another machine, use `http://<manager_ip>:8080`.

Results are kept when you stop, and running again with the same study name continues the
study.

## Requirements

- **Manager:** Docker with Compose, `make`, `git` and `python3-venv`
- **Workers:** Docker, the NVIDIA driver and Container Toolkit, and SSH login from the
  manager with a key. The example uses CUDA 13, which needs driver 580+ and an RTX 20
  series GPU or newer.

Workers must reach port 5432 on the manager. The dashboard has no login, so use this on a
trusted network only.

## Notes

- **Datasets:** `/data` in a worker is a Docker volume on that machine. To use an existing
  folder, replace `data:/data` in `nodes/worker/compose.yaml`, for example with
  `/mnt/datasets:/data`.
- **Password:** don't change it after the first run, or the workers can't connect.
- **"IPv4 forwarding is disabled" warning:** other machines may not reach the database. On
  the manager, run `sudo sysctl -w net.ipv4.ip_forward=1`.
