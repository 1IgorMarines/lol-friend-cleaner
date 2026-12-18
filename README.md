# LoL Friend Cleaner — limpa amigos inativos do League of Legends

Tem 300 amigos e metade não joga há anos? Esta janelinha descobre **há quantos dias cada amigo não joga LoL** e remove de uma vez quem você escolher.

![LoL Friend Cleaner](docs/screenshot.png)

- 🔎 Verifica a **última partida de LoL** de cada amigo
- ☑️ Já marca quem está **sem jogar há mais de X dias** (você escolhe o X)
- 👀 Você **revisa a lista** e desmarca quem quiser manter
- 🧹 Quer zerar a lista? **Marcar todos** e pronto (nem precisa esperar a verificação)
- 🗑️ Remove os selecionados com **um clique + confirmação**
- 📝 Anota todo mundo que saiu em `removidos.txt`, para readicionar se mudar de ideia

Sem instalar nada: é um script PowerShell que já vem no Windows. Só conversa com a API local do próprio cliente do LoL.

## Como usar

1. Baixe o projeto: botão verde **Code → Download ZIP** e extraia em uma pasta.
2. Abra o cliente do LoL e faça login.
3. Dê dois cliques em **`Limpa Amigos.bat`**.
4. Clique em **Escanear** e espere a barra encher (com uns 300 amigos leva alguns minutos).
5. Ajuste os dias, revise os marcados e clique em **Remover selecionados**.

> **Removendo muita gente?** O servidor da Riot limita remoções seguidas. A ferramenta remove em lotes, confere quem saiu de verdade e espera sozinha quando bate no limite, então pode levar alguns minutos. Quem não sair fica em vermelho: é só clicar em Remover de novo mais tarde.

## Regras de segurança

- Nada é removido sem você clicar em **Remover** e confirmar.
- Quem está **online** agora nunca é marcado automaticamente.
- Amigos que **nunca jogaram LoL** (ex.: só Valorant) só são marcados se você ligar a opção.
- Se der erro ao consultar alguém, ele fica cinza e **não** é marcado.

## Requisitos

- Windows 10 ou 11 (PowerShell 5.1, já incluso)
- Cliente do League of Legends aberto e logado

## Aviso

Projeto independente, sem relação com a Riot Games. Usa a API local do cliente (LCU), que a Riot não suporta oficialmente; use por sua conta e risco. Remover um amigo não tem volta (só mandando pedido de novo). League of Legends é marca registrada da Riot Games, Inc.

Do mesmo autor: [LoL Auto](https://github.com/1IgorMarines/lol-auto) — auto accept, auto ban e auto pick por rota.

## Licença

[MIT](LICENSE)
