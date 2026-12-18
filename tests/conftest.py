"""Dublês do WorkspaceClient: nenhum teste fala com o Databricks nem com a ANS."""
from types import SimpleNamespace

import pytest
from databricks.sdk.errors import NotFound


class FilesFalso:
    """Volume em memória: caminho -> bytes. Diretórios são derivados dos caminhos."""

    def __init__(self, arquivos: dict[str, bytes] | None = None, falhar_upload: bool = False):
        self.arquivos = dict(arquivos or {})
        self.falhar_upload = falhar_upload

    def get_metadata(self, caminho):
        if caminho not in self.arquivos:
            raise NotFound(caminho)
        return SimpleNamespace(content_length=len(self.arquivos[caminho]))

    def list_directory_contents(self, base):
        prefixo = base.rstrip("/") + "/"
        filhos = {c[len(prefixo):].split("/")[0]: "/" in c[len(prefixo):]
                  for c in self.arquivos if c.startswith(prefixo)}
        if not filhos:
            raise NotFound(base)
        return [SimpleNamespace(name=n, is_directory=d) for n, d in sorted(filhos.items())]

    def download(self, caminho):
        import io
        return SimpleNamespace(contents=io.BytesIO(self.arquivos[caminho]))

    def upload(self, caminho, conteudo, overwrite=False):
        if self.falhar_upload:
            raise PermissionError("sem permissão no volume")
        if caminho in self.arquivos and not overwrite:
            raise FileExistsError(caminho)
        self.arquivos[caminho] = conteudo.read()


@pytest.fixture
def workspace():
    def criar(arquivos=None, **kw):
        return SimpleNamespace(files=FilesFalso(arquivos, **kw))
    return criar


@pytest.fixture(autouse=True)
def sem_resumo_do_github(monkeypatch):
    """Os testes rodam no CI com GITHUB_STEP_SUMMARY definido. Sem isto, o relatório dos dublês
    (ex.: a divergência simulada de 2026-09-01) ia para o resumo do run como se fosse prd."""
    monkeypatch.delenv("GITHUB_STEP_SUMMARY", raising=False)
