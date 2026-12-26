"""Example: tune a small MNIST classifier. Replace `objective` with your own.

Every worker container runs this same file; they cooperate only through the
study stored in Postgres.
"""
import os

import numpy as np
import optuna
import torch
from torch import nn
from torch.utils.data import DataLoader
from torchvision import datasets, transforms

DEVICE = "cuda" if torch.cuda.is_available() else "cpu"
DATA_DIR = os.environ.get("DATA_DIR", "/data")
SEED = int(os.environ.get("SEED", 0))  # different for each worker
EPOCHS = 5


def objective(trial: optuna.Trial) -> float:
    # Weights, dropout and shuffling. Saved with the trial so it can be repeated.
    seed = SEED + trial.number
    torch.manual_seed(seed)
    trial.set_user_attr("seed", seed)

    lr = trial.suggest_float("lr", 1e-4, 1e-1, log=True)
    hidden = trial.suggest_int("hidden", 32, 512, log=True)
    dropout = trial.suggest_float("dropout", 0.0, 0.5)
    batch_size = trial.suggest_categorical("batch_size", [64, 128, 256])

    to_tensor = transforms.ToTensor()
    train_set = datasets.MNIST(DATA_DIR, train=True, download=True, transform=to_tensor)
    # Tune on a validation split; keep the MNIST test set for the final model.
    train_set, val_set = torch.utils.data.random_split(
        train_set, [50_000, 10_000], generator=torch.Generator().manual_seed(0)
    )
    train_loader = DataLoader(train_set, batch_size=batch_size, shuffle=True, num_workers=2)
    val_loader = DataLoader(val_set, batch_size=1000, num_workers=2)

    model = nn.Sequential(
        nn.Flatten(), nn.Linear(28 * 28, hidden), nn.ReLU(), nn.Dropout(dropout), nn.Linear(hidden, 10)
    ).to(DEVICE)
    optimizer = torch.optim.Adam(model.parameters(), lr=lr)

    accuracy = 0.0
    for epoch in range(EPOCHS):
        model.train()
        for x, y in train_loader:
            optimizer.zero_grad()
            nn.functional.cross_entropy(model(x.to(DEVICE)), y.to(DEVICE)).backward()
            optimizer.step()

        model.eval()
        correct = 0
        with torch.no_grad():
            for x, y in val_loader:
                correct += (model(x.to(DEVICE)).argmax(1) == y.to(DEVICE)).sum().item()
        accuracy = correct / len(val_set)

        trial.report(accuracy, epoch)
        if trial.should_prune():
            raise optuna.TrialPruned()
    return accuracy


if __name__ == "__main__":
    print(f"device: {DEVICE}")
    # The heartbeat marks trials of dead workers as failed and queues them again.
    storage = optuna.storages.RDBStorage(
        os.environ["STORAGE_URL"],
        heartbeat_interval=30,
        heartbeat_stale_trial_callback=optuna.storages.RetryHeartbeatStaleTrialCallback(max_retry=2),
    )
    study = optuna.create_study(
        study_name=os.environ["STUDY_NAME"],
        storage=storage,
        direction="maximize",
        load_if_exists=True,
    )
    # The trial count is mixed in so that a restarted worker doesn't suggest the
    # same parameters again.
    sampler_seed = np.random.SeedSequence([SEED, len(study.trials)]).generate_state(1)[0]
    study.sampler = optuna.samplers.TPESampler(seed=int(sampler_seed))
    # N_TRIALS is shared by all workers, unlike optimize(n_trials=...).
    finished = (optuna.trial.TrialState.COMPLETE, optuna.trial.TrialState.PRUNED)
    n_trials = int(os.environ["N_TRIALS"])
    if len(study.get_trials(deepcopy=False, states=finished)) < n_trials:
        study.optimize(objective, callbacks=[optuna.study.MaxTrialsCallback(n_trials, states=finished)])
    print(f"done, best so far: {study.best_value:.4f} {study.best_params}")
