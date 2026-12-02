# GitHub 推送凭据配置说明（维护者向）

本仓库已在本机完成 `git init` / `git add` / `git commit` / `git remote add`，
**只差最后一步 `git push -u origin main`**。这一步需要 GitHub 的推送凭据。

---

## 一、为什么不能用「账号密码」

GitHub 自 **2021 年 8 月 13 日** 起，已在 GitHub.com 上全面停止「账号 + 登录密码」的
Git 操作认证，命令行 `git push` 必须改用以下三者之一：

| 方式 | 说明 |
| --- | --- |
| Personal Access Token（PAT） | 推荐。HTTPS 推送时用 token 代替密码 |
| SSH Key | 用 `git@github.com:...` 地址，免密码 |
| OAuth / GitHub App token | 集成场景，个人用不到 |

用登录密码推送会得到：

```
remote: Support for password authentication was removed on August 13, 2021.
remote: Please use a personal access token instead.
fatal: Authentication failed for 'https://github.com/...'
```

> 官方公告：<https://github.blog/changelog/2021-08-12-git-password-authentication-is-shutting-down/>

所以：**登录密码不是上传密码**。上传密码需要单独「生成」一个 token。

---

## 二、生成上传用的 Token（约 1 分钟）

### 方案 A：Fine-grained token（推荐，权限最小）

1. 打开并登录 <https://github.com/settings/personal-access-tokens>
   （路径：右上角头像 → **Settings** → 左侧最底部 **Developer settings**
   → **Personal access tokens** → **Fine-grained tokens**）
2. 点 **Generate new token**
3. 填写：
   - **Token name**：`valkyrie-control-push`
   - **Expiration**：建议 30 天（够用且会自动失效）
   - **Resource owner**：选自己的账号
   - **Repository access**：选 **Only select repositories**
     → 勾选 `Valkyrie-Control-For-macOS`
   - **Permissions** → **Repository permissions**：
     - `Contents` = **Read and write** ← 推送代码必须
     - `Metadata` = Read-only（默认自动带上）
4. 点 **Generate token**，复制生成的字符串（一长串以 `github_pat_`
   开头的字符）。**它只显示一次，关掉页面就看不到了。**

### 方案 B：Classic token（最省事）

1. 打开 <https://github.com/settings/tokens>
   （Developer settings → Personal access tokens → **Tokens (classic)**）
2. **Generate new token (classic)**
3. Note 填 `valkyrie-control-push`，Expiration 选 30 days，
   勾选 **`repo`** 这一项（整组），其余不用勾
4. Generate，复制 `ghp_...` 字符串

> 若仓库为 private，classic token 必须勾 `repo`；fine-grained 只要选到该仓库即可。

---

## 三、把 Token 安全地存到本机（关键：不要写进仓库）

本机目前 **没有配置 credential helper、也没有保存任何 GitHub 凭据**。
推荐用 macOS 自带的「钥匙串」保存，token 只进系统钥匙串，不落任何明文文件、
不进 shell 历史、不会被 commit。

### 一键脚本（推荐）

在本仓库根目录执行：

```bash
bash Tools/setup_github_token.sh
```

脚本会：静默提示输入 GitHub 用户名与 token（输入不回显）→ 配置本仓库
`credential.helper osxkeychain` → 用 `git credential approve` 写入钥匙串 →
验证可取回。之后 `git push` 会自动从钥匙串取凭据，无需再输。

### 等价的手工命令

```bash
cd <本仓库目录>
git config credential.helper osxkeychain

# 把 <TOKEN> 换成刚才复制的 token；引号内的值不会进入命令历史之外的文件
printf 'protocol=https\nhost=github.com\nusername=ARMINCHEN789\npassword=<TOKEN>\n' \
  | git credential approve
```

验证是否存好：

```bash
printf 'protocol=https\nhost=github.com\n' | git credential fill
# 应回显 username=... 与 password=...（说明钥匙串里有了）
```

### 其它可选方式

- **SSH（一劳永逸，免 token）**：
  `ssh-keygen -t ed25519 -C "your@email"` → 把 `~/.ssh/id_ed25519.pub`
  加到 <https://github.com/settings/keys> →
  `git remote set-url origin git@github.com:ARMINCHEN789/Valkyrie-Control-For-macOS.git`
- **GitHub CLI**：`brew install gh` → `gh auth login` → 按提示选 HTTPS + token

---

## 四、交给 WorkBuddy 完成上传

凭据存进本机钥匙串后，只需回复一句「已存好」，我会执行：

```bash
git push -u origin main
```

如果你不方便在本机存，也可以**只把 token 发给我**（不要发登录密码），
我用一次性环境变量完成推送，不写入任何文件：

```bash
GIT_ASKPASS=... git push -u origin main   # token 仅存在于当次进程内存
```

---

## 五、安全注意事项

- **绝不要**把 token 或登录密码写进仓库文件、README、`git remote` 地址或提交信息。
  本仓库 `.gitignore` 已排除 `*.token`、`*.env`、`credentials*` 等常见凭据文件。
- **不要**把 token 拼进 remote URL（如 `https://user:token@github.com/...`），
  它会明文留在 `.git/config` 里，且会出现在日志与进程列表中。
- 若登录密码曾以明文形式出现在聊天、截图或终端里，建议尽快在
  <https://github.com/settings/security> 修改，并开启两步验证（2FA）。
- token 权限按最小原则（只勾 `Contents: read/write`、只授权这一个仓库），
  上传完成后可在同一页面 **Revoke** 立即作废。
- 推送目标是公开仓库时，仓库内所有文件（含源码与截图）都会公开，请确认无敏感信息。

---

## 六、当前本地仓库状态

| 项 | 值 |
| --- | --- |
| 目录 | `Valkyrie-Control-For-macOS/` |
| 分支 | `main` |
| 远端 | `https://github.com/ARMINCHEN789/Valkyrie-Control-For-macOS.git` |
| 提交 | 已创建（含源码、README、LICENSE、6 张软件截图、30 张主题图） |
| 凭据 | 未保存（按上面第三步操作） |
| 待执行 | `git push -u origin main` |
