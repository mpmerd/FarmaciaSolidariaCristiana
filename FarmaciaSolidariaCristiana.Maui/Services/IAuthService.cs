using FarmaciaSolidariaCristiana.Maui.Models;

namespace FarmaciaSolidariaCristiana.Maui.Services;

/// <summary>
/// Interfaz para el servicio de autenticación
/// </summary>
public interface IAuthService
{
    /// <summary>
    /// Indica si el usuario está autenticado
    /// </summary>
    bool IsAuthenticated { get; }
    
    /// <summary>
    /// Verifica si el usuario está autenticado (async)
    /// </summary>
    Task<bool> IsAuthenticatedAsync();
    
    /// <summary>
    /// Obtiene el token JWT actual
    /// </summary>
    Task<string?> GetTokenAsync();
    
    /// <summary>
    /// Obtiene la información del usuario actual
    /// </summary>
    Task<UserInfo?> GetCurrentUserAsync();
    
    /// <summary>
    /// Obtiene la información del usuario actual (alias)
    /// </summary>
    Task<UserInfo?> GetUserInfoAsync();
    
    /// <summary>
    /// Verifica si el usuario tiene un rol específico
    /// </summary>
    Task<bool> IsInRoleAsync(string role);
    
    /// <summary>
    /// Verifica si el usuario tiene alguno de los roles especificados
    /// </summary>
    Task<bool> IsInAnyRoleAsync(params string[] roles);
    
    /// <summary>
    /// Inicia sesión
    /// </summary>
    Task<ApiResponse<LoginResponse>> LoginAsync(string email, string password);
    
    /// <summary>
    /// Cierra sesión
    /// </summary>
    Task LogoutAsync();
    
    /// <summary>
    /// Registra un nuevo usuario
    /// </summary>
    Task<ApiResponse<LoginResponse>> RegisterAsync(RegisterRequest request);
    
    /// <summary>
    /// Refresca el token: canjea el refresh token guardado por un nuevo par de tokens
    /// </summary>
    Task<TokenRefreshResult> RefreshTokenAsync();
}

/// <summary>
/// Resultado de intentar renovar la sesión con el refresh token
/// </summary>
public enum TokenRefreshResult
{
    /// <summary>
    /// La sesión se renovó: se guardaron token y refresh token nuevos
    /// </summary>
    Refreshed = 0,

    /// <summary>
    /// El servidor rechazó el refresh token de forma definitiva (sesión terminada)
    /// </summary>
    Rejected = 1,

    /// <summary>
    /// No se pudo renovar por un fallo transitorio (sin conexión, servidor caído, etc.)
    /// </summary>
    Unavailable = 2
}
