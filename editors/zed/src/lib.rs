use zed_extension_api::{self as zed, settings::LspSettings};

struct GuslExtension;

impl zed::Extension for GuslExtension {
    fn new() -> Self {
        Self
    }

    fn language_server_command(
        &mut self,
        id: &zed::LanguageServerId,
        worktree: &zed::Worktree,
    ) -> zed::Result<zed::Command> {
        let settings = LspSettings::for_worktree(id.as_ref(), worktree)?;
        let binary = settings.binary.unwrap_or_default();
        let command = binary
            .path
            .or_else(|| worktree.which("gusllsp"))
            .ok_or_else(|| "Install gusllsp on PATH or set lsp.gusllsp.binary.path".to_string())?;

        Ok(zed::Command {
            command,
            args: binary.arguments.unwrap_or_default(),
            env: binary.env.unwrap_or_default().into_iter().collect(),
        })
    }

    fn language_server_workspace_configuration(
        &mut self,
        id: &zed::LanguageServerId,
        worktree: &zed::Worktree,
    ) -> zed::Result<Option<zed::serde_json::Value>> {
        let settings = LspSettings::for_worktree(id.as_ref(), worktree)?;
        Ok(settings.settings.or(settings.initialization_options))
    }
}

zed::register_extension!(GuslExtension);
