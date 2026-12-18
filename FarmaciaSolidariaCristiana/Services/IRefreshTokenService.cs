namespace FarmaciaSolidariaCristiana.Services
{
    /// <summary>
    /// Servicio para gestionar los refresh tokens de la API móvil
    /// </summary>
    public interface IRefreshTokenService
    {
        /// <summary>
        /// Emite un nuevo refresh token para el usuario
        /// </summary>
        Task<(string Token, DateTime ExpiresAtUtc)> IssueAsync(string userId);

        /// <summary>
        /// Canjea un refresh token: lo deja sin uso y devuelve el ID del usuario al que pertenece.
        /// Devuelve null si el token es inválido, está expirado o se detectó su reutilización.
        /// </summary>
        Task<string?> RedeemAsync(string refreshToken);

        /// <summary>
        /// Revoca un refresh token concreto
        /// </summary>
        Task RevokeAsync(string refreshToken);

        /// <summary>
        /// Revoca todos los refresh tokens activos del usuario
        /// </summary>
        Task RevokeAllAsync(string userId);
    }
}
