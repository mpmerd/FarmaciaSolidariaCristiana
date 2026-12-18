using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;
using Microsoft.AspNetCore.Identity;

namespace FarmaciaSolidariaCristiana.Models;

/// <summary>
/// Refresh token de la app móvil (API REST). Permite renovar el token JWT sin
/// volver a iniciar sesión mientras la app se use dentro de su vigencia
/// (JwtSettings:RefreshExpirationDays). Se almacena solo el hash SHA-256.
/// </summary>
public class RefreshToken
{
    [Key]
    public int Id { get; set; }

    /// <summary>
    /// ID del usuario de Identity
    /// </summary>
    [Required]
    [StringLength(450)]
    public string UserId { get; set; } = string.Empty;

    /// <summary>
    /// Navegación al usuario de Identity
    /// </summary>
    [ForeignKey("UserId")]
    public virtual IdentityUser? User { get; set; }

    /// <summary>
    /// Hash SHA-256 (hex) del refresh token
    /// </summary>
    [Required]
    [StringLength(64)]
    public string TokenHash { get; set; } = string.Empty;

    /// <summary>
    /// Fecha de emisión (UTC)
    /// </summary>
    public DateTime CreatedAtUtc { get; set; } = DateTime.UtcNow;

    /// <summary>
    /// Fecha de expiración (UTC)
    /// </summary>
    public DateTime ExpiresAtUtc { get; set; }

    /// <summary>
    /// Fecha en que el token se dejó de usar: al renovarse, al cerrar sesión o al revocarse
    /// </summary>
    public DateTime? RevokedAtUtc { get; set; }

    /// <summary>
    /// True si el token se dejó de usar por una renovación (rotación), lo que habilita
    /// la ventana de gracia para reenvíos; false para revocaciones explícitas
    /// (cierre de sesión, cambio de contraseña, reutilización detectada).
    /// </summary>
    public bool RevokedByRotation { get; set; }
}
