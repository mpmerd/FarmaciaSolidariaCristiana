using System.Security.Cryptography;
using System.Text;
using FarmaciaSolidariaCristiana.Data;
using FarmaciaSolidariaCristiana.Models;
using Microsoft.EntityFrameworkCore;

namespace FarmaciaSolidariaCristiana.Services;

/// <summary>
/// Gestiona los refresh tokens de la API móvil. Cada renovación canjea el token
/// anterior por uno nuevo (rotación): si un token ya canjeado vuelve a usarse
/// fuera del margen de tolerancia, se considera robado y se revocan todas las
/// sesiones del usuario.
/// </summary>
public class RefreshTokenService : IRefreshTokenService
{
    /// <summary>
    /// Tiempo durante el cual se acepta de nuevo un token recién canjeado.
    /// Cubre el caso en que la respuesta del servidor se pierde y el cliente reenvía el token original.
    /// </summary>
    private static readonly TimeSpan ReuseGraceWindow = TimeSpan.FromSeconds(60);

    private readonly ApplicationDbContext _context;
    private readonly IConfiguration _configuration;
    private readonly ILogger<RefreshTokenService> _logger;

    public RefreshTokenService(
        ApplicationDbContext context,
        IConfiguration configuration,
        ILogger<RefreshTokenService> logger)
    {
        _context = context;
        _configuration = configuration;
        _logger = logger;
    }

    /// <inheritdoc />
    public async Task<(string Token, DateTime ExpiresAtUtc)> IssueAsync(string userId)
    {
        var now = DateTime.UtcNow;
        var expiresAtUtc = now.AddDays(GetRefreshExpirationDays());
        var token = Convert.ToBase64String(RandomNumberGenerator.GetBytes(64));

        _context.RefreshTokens.Add(new RefreshToken
        {
            UserId = userId,
            TokenHash = Hash(token),
            CreatedAtUtc = now,
            ExpiresAtUtc = expiresAtUtc
        });

        await _context.SaveChangesAsync();

        await _context.RefreshTokens
            .Where(t => t.UserId == userId && t.ExpiresAtUtc < now)
            .ExecuteDeleteAsync();

        return (token, expiresAtUtc);
    }

    /// <inheritdoc />
    public async Task<string?> RedeemAsync(string refreshToken)
    {
        if (string.IsNullOrWhiteSpace(refreshToken))
        {
            return null;
        }

        var hash = Hash(refreshToken);
        var now = DateTime.UtcNow;

        var claimed = await _context.RefreshTokens
            .Where(t => t.TokenHash == hash && t.RevokedAtUtc == null && t.ExpiresAtUtc > now)
            .ExecuteUpdateAsync(setters => setters
                .SetProperty(t => t.RevokedAtUtc, now)
                .SetProperty(t => t.RevokedByRotation, true));

        if (claimed == 1)
        {
            return await _context.RefreshTokens
                .AsNoTracking()
                .Where(t => t.TokenHash == hash)
                .Select(t => t.UserId)
                .SingleAsync();
        }

        var stored = await _context.RefreshTokens
            .AsNoTracking()
            .SingleOrDefaultAsync(t => t.TokenHash == hash);

        if (stored == null || stored.ExpiresAtUtc <= now)
        {
            return null;
        }

        // La gracia solo aplica a tokens canjeados por rotación (reenvío por respuesta
        // perdida); una revocación explícita nunca la habilita.
        if (stored.RevokedByRotation && stored.RevokedAtUtc >= now - ReuseGraceWindow)
        {
            return stored.UserId;
        }

        _logger.LogWarning(
            "Reutilización de refresh token detectada para el usuario {UserId}: se revocan todas sus sesiones",
            stored.UserId);

        await RevokeAllAsync(stored.UserId);

        return null;
    }

    /// <inheritdoc />
    public async Task RevokeAsync(string refreshToken)
    {
        if (string.IsNullOrWhiteSpace(refreshToken))
        {
            return;
        }

        var hash = Hash(refreshToken);
        var now = DateTime.UtcNow;

        await _context.RefreshTokens
            .Where(t => t.TokenHash == hash && t.RevokedAtUtc == null)
            .ExecuteUpdateAsync(setters => setters.SetProperty(t => t.RevokedAtUtc, now));
    }

    /// <inheritdoc />
    public async Task RevokeAllAsync(string userId)
    {
        var now = DateTime.UtcNow;

        await _context.RefreshTokens
            .Where(t => t.UserId == userId && t.RevokedAtUtc == null)
            .ExecuteUpdateAsync(setters => setters.SetProperty(t => t.RevokedAtUtc, now));
    }

    private static string Hash(string token)
    {
        return Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(token)));
    }

    private int GetRefreshExpirationDays()
    {
        var days = _configuration.GetSection("JwtSettings")["RefreshExpirationDays"];
        return int.TryParse(days, out var value) && value > 0 ? value : 14;
    }
}
