using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using FarmaciaSolidariaCristiana.Maui.Helpers;
using FarmaciaSolidariaCristiana.Maui.Models;

namespace FarmaciaSolidariaCristiana.Maui.Services;

/// <summary>
/// Implementación del servicio de autenticación
/// </summary>
public class AuthService : IAuthService
{
    /// <summary>
    /// Margen de seguridad: se renueva el token cuando le quedan menos de estos minutos,
    /// para no enviar tokens a punto de expirar (relojes de dispositivo desviados).
    /// </summary>
    private const int TokenRefreshMarginMinutes = 2;

    private readonly HttpClient _httpClient;
    private readonly JsonSerializerOptions _jsonOptions;

    /// <summary>
    /// Evita renovaciones concurrentes (ApiService, SignalR y polling pueden pedir
    /// el token a la vez): una sola petición de refresh en vuelo.
    /// </summary>
    private readonly SemaphoreSlim _refreshLock = new(1, 1);

    private UserInfo? _currentUser;
    private bool _isAuthenticated;

    public AuthService(HttpClient httpClient)
    {
        _httpClient = httpClient;
        _jsonOptions = new JsonSerializerOptions
        {
            PropertyNameCaseInsensitive = true
        };
    }

    public bool IsAuthenticated => _isAuthenticated;

    public async Task<bool> IsAuthenticatedAsync()
    {
        var token = await GetTokenAsync();
        return !string.IsNullOrEmpty(token);
    }

    public async Task<string?> GetTokenAsync()
    {
        try
        {
            await _refreshLock.WaitAsync();
            try
            {
                var token = await SecureStorage.GetAsync(Constants.AuthTokenKey);

                if (string.IsNullOrEmpty(token))
                {
                    _isAuthenticated = false;
                    return null;
                }

                if (await TokenExpiraProntoAsync())
                {
                    var outcome = await RefreshSessionCoreAsync();
                    if (outcome == TokenRefreshResult.Rejected)
                    {
                        await LogoutAsync();
                        return null;
                    }

                    if (outcome == TokenRefreshResult.Refreshed)
                    {
                        token = await SecureStorage.GetAsync(Constants.AuthTokenKey);
                    }
                }

                _isAuthenticated = true;
                return token;
            }
            finally
            {
                _refreshLock.Release();
            }
        }
        catch
        {
            _isAuthenticated = false;
            return null;
        }
    }

    /// <summary>
    /// Indica si el token guardado expiró o está a punto de expirar
    /// </summary>
    private async Task<bool> TokenExpiraProntoAsync()
    {
        var expirationStr = await SecureStorage.GetAsync(Constants.TokenExpirationKey);
        if (string.IsNullOrEmpty(expirationStr))
        {
            return false;
        }

        if (!DateTime.TryParse(expirationStr, out var expiration))
        {
            return true;
        }

        return expiration <= DateTime.UtcNow.AddMinutes(TokenRefreshMarginMinutes);
    }

    public async Task<UserInfo?> GetCurrentUserAsync()
    {
        if (_currentUser != null)
            return _currentUser;

        try
        {
            var userId = await SecureStorage.GetAsync(Constants.UserIdKey);
            var email = await SecureStorage.GetAsync(Constants.UserEmailKey);
            var userName = await SecureStorage.GetAsync(Constants.UserNameKey);
            var rolesJson = await SecureStorage.GetAsync(Constants.UserRolesKey);

            if (string.IsNullOrEmpty(userId))
                return null;

            var roles = new List<string>();
            if (!string.IsNullOrEmpty(rolesJson))
            {
                roles = JsonSerializer.Deserialize<List<string>>(rolesJson, _jsonOptions) ?? new List<string>();
            }

            _currentUser = new UserInfo
            {
                Id = userId,
                Email = email ?? string.Empty,
                UserName = userName ?? string.Empty,
                Roles = roles
            };

            return _currentUser;
        }
        catch
        {
            return null;
        }
    }

    public Task<UserInfo?> GetUserInfoAsync() => GetCurrentUserAsync();

    public async Task<bool> IsInRoleAsync(string role)
    {
        var user = await GetCurrentUserAsync();
        return user?.Roles.Contains(role, StringComparer.OrdinalIgnoreCase) ?? false;
    }

    public async Task<bool> IsInAnyRoleAsync(params string[] roles)
    {
        var user = await GetCurrentUserAsync();
        if (user == null) return false;
        
        return roles.Any(r => user.Roles.Contains(r, StringComparer.OrdinalIgnoreCase));
    }

    public async Task<ApiResponse<LoginResponse>> LoginAsync(string email, string password)
    {
        try
        {
            var request = new LoginRequest { Email = email, Password = password };
            var response = await _httpClient.PostAsJsonAsync("/api/auth/login", request);
            
            var content = await response.Content.ReadAsStringAsync();
            
            // Verificar si la respuesta es HTML (error del servidor)
            if (content.TrimStart().StartsWith("<", StringComparison.OrdinalIgnoreCase))
            {
                return new ApiResponse<LoginResponse>
                {
                    Success = false,
                    Message = $"Error del servidor (HTTP {response.StatusCode}). El servidor devolvió HTML en lugar de JSON."
                };
            }
            
            // Verificar si el contenido está vacío
            if (string.IsNullOrWhiteSpace(content))
            {
                return new ApiResponse<LoginResponse>
                {
                    Success = false,
                    Message = $"Error del servidor (HTTP {response.StatusCode}). Respuesta vacía."
                };
            }
            
            var result = JsonSerializer.Deserialize<ApiResponse<LoginResponse>>(content, _jsonOptions);

            if (result?.Success == true && result.Data != null)
            {
                await SaveAuthDataAsync(result.Data);
                _isAuthenticated = true;
            }

            return result ?? new ApiResponse<LoginResponse> 
            { 
                Success = false, 
                Message = Constants.ErrorGenerico 
            };
        }
        catch (HttpRequestException ex)
        {
            return new ApiResponse<LoginResponse>
            {
                Success = false,
                Message = $"{Constants.ErrorConexion}: {ex.Message}"
            };
        }
        catch (JsonException ex)
        {
            return new ApiResponse<LoginResponse>
            {
                Success = false,
                Message = $"Error de formato JSON: {ex.Message}"
            };
        }
        catch (Exception ex)
        {
            return new ApiResponse<LoginResponse>
            {
                Success = false,
                Message = ex.Message
            };
        }
    }

    public async Task LogoutAsync()
    {
        string? refreshToken = null;
        try
        {
            refreshToken = await SecureStorage.GetAsync(Constants.RefreshTokenKey);

            // Limpiar SecureStorage
            SecureStorage.Remove(Constants.AuthTokenKey);
            SecureStorage.Remove(Constants.RefreshTokenKey);
            SecureStorage.Remove(Constants.UserIdKey);
            SecureStorage.Remove(Constants.UserEmailKey);
            SecureStorage.Remove(Constants.UserNameKey);
            SecureStorage.Remove(Constants.UserRolesKey);
            SecureStorage.Remove(Constants.TokenExpirationKey);
        }
        catch
        {
            // Ignorar errores al limpiar
        }
        
        _currentUser = null;
        _isAuthenticated = false;

        // Revocar el refresh token en el servidor (mejor esfuerzo, sin bloquear el logout)
        if (!string.IsNullOrEmpty(refreshToken))
        {
            _ = RevokeServerSessionAsync(refreshToken);
        }
        
        await Task.CompletedTask;
    }

    /// <summary>
    /// Informa al servidor del cierre de sesión para invalidar el refresh token
    /// </summary>
    private async Task RevokeServerSessionAsync(string refreshToken)
    {
        try
        {
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            await _httpClient.PostAsJsonAsync("/api/auth/logout", new { RefreshToken = refreshToken }, cts.Token);
        }
        catch
        {
            // Mejor esfuerzo: si falla, el refresh token expira solo a los 14 días
        }
    }

    public async Task<ApiResponse<LoginResponse>> RegisterAsync(RegisterRequest request)
    {
        try
        {
            var response = await _httpClient.PostAsJsonAsync("/api/auth/register", request);
            var content = await response.Content.ReadAsStringAsync();
            var result = JsonSerializer.Deserialize<ApiResponse<LoginResponse>>(content, _jsonOptions);

            if (result?.Success == true && result.Data != null)
            {
                await SaveAuthDataAsync(result.Data);
                _isAuthenticated = true;
            }

            return result ?? new ApiResponse<LoginResponse>
            {
                Success = false,
                Message = Constants.ErrorGenerico
            };
        }
        catch (HttpRequestException)
        {
            return new ApiResponse<LoginResponse>
            {
                Success = false,
                Message = Constants.ErrorConexion
            };
        }
        catch (Exception ex)
        {
            return new ApiResponse<LoginResponse>
            {
                Success = false,
                Message = ex.Message
            };
        }
    }

    public async Task<TokenRefreshResult> RefreshTokenAsync()
    {
        try
        {
            await _refreshLock.WaitAsync();
            try
            {
                return await RefreshSessionCoreAsync();
            }
            finally
            {
                _refreshLock.Release();
            }
        }
        catch
        {
            return TokenRefreshResult.Unavailable;
        }
    }

    /// <summary>
    /// Renovación propiamente dicha. Se asume que quien la llama ya tiene el candado.
    /// </summary>
    private async Task<TokenRefreshResult> RefreshSessionCoreAsync()
    {
        var refreshToken = await SecureStorage.GetAsync(Constants.RefreshTokenKey);
        if (string.IsNullOrEmpty(refreshToken))
        {
            return TokenRefreshResult.Rejected;
        }

        var request = new { RefreshToken = refreshToken };
        var response = await _httpClient.PostAsJsonAsync("/api/auth/refresh", request);

        if (response.StatusCode == HttpStatusCode.Unauthorized || response.StatusCode == HttpStatusCode.BadRequest)
        {
            return TokenRefreshResult.Rejected;
        }

        if (!response.IsSuccessStatusCode)
        {
            return TokenRefreshResult.Unavailable;
        }

        var content = await response.Content.ReadAsStringAsync();
        var result = JsonSerializer.Deserialize<ApiResponse<LoginResponse>>(content, _jsonOptions);

        if (result?.Success != true || result.Data == null)
        {
            return TokenRefreshResult.Unavailable;
        }

        await SaveAuthDataAsync(result.Data);
        return TokenRefreshResult.Refreshed;
    }

    private async Task SaveAuthDataAsync(LoginResponse data)
    {
        await SecureStorage.SetAsync(Constants.AuthTokenKey, data.Token);
        await SecureStorage.SetAsync(Constants.RefreshTokenKey, data.RefreshToken);
        await SecureStorage.SetAsync(Constants.TokenExpirationKey, data.Expiration.ToString("O"));
        await SecureStorage.SetAsync(Constants.UserIdKey, data.User.Id);
        await SecureStorage.SetAsync(Constants.UserEmailKey, data.User.Email);
        await SecureStorage.SetAsync(Constants.UserNameKey, data.User.UserName);
        await SecureStorage.SetAsync(Constants.UserRolesKey, JsonSerializer.Serialize(data.User.Roles));
        
        _currentUser = data.User;
    }
}
