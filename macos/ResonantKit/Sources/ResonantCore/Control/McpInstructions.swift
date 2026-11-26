public enum McpInstructions {
    public static let text = """
        The user can see this tab's status, project notes, linked pull requests, and todo list in the Resonant window.
        Publish your plan with `todos_write` and keep it current with `todos_update` as the work progresses.
        If a call returns `operation_expired`, read the current state before acting again. The first call may have succeeded.
        """
}
