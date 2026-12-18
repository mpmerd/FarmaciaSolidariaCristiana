using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using System.Text;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.Mvc;
using Microsoft.IdentityModel.Tokens;
using FarmaciaSolidariaCristiana.Api.Models;
using FarmaciaSolidariaCristiana.Services;

namespace FarmaciaSolidariaCristiana.Api.Controllers
{
    /// <summary>
    /// Controlador de autenticación para la API.
    /// Maneja login, refresh tokens y validación de usuarios.
    /// </summary>
    public class AuthController : ApiBaseController
    {
        private readonly UserManager<IdentityUser> _userManager;
        private readonly SignInManager<IdentityUser> _signInManager;
        private readonly IConfiguration _configuration;
        private readonly IEmailVerificationService _emailVerificationService;
        private readonly IEmailService _emailService;
        private readonly IRefreshTokenService _refreshTokenService;
        private readonly ILogger<AuthController> _logger;

        public AuthController(
            UserManager<IdentityUser> userManager,
            SignInManager<IdentityUser> signInManager,
            IConfiguration configuration,
            IEmailVerificationService emailVerificationService,
            IEmailService emailService,
            IRefreshTokenService refreshTokenService,
            ILogger<AuthController> logger)
        {
            _userManager = userManager;
            _signInManager = signInManager;
            _configuration = configuration;
            _emailVerificationService = emailVerificationService;
            _emailService = emailService;
            _refreshTokenService = refreshTokenService;
            _logger = logger;
        }

        /// <summary>
        /// Inicia sesión y retorna un token JWT
        /// </summary>
        /// <param name="model">Credenciales de login</param>
        /// <returns>Token JWT y datos del usuario</returns>
        [HttpPost("login")]
        [AllowAnonymous]
        [ProducesResponseType(typeof(ApiResponse<LoginResponseDto>), 200)]
        [ProducesResponseType(typeof(ApiResponse<object>), 400)]
        [ProducesResponseType(typeof(ApiResponse<object>), 401)]
        public async Task<IActionResult> Login([FromBody] LoginRequestDto model)
        {
            try
            {
                if (!ModelState.IsValid)
                {
                    return ApiError("Datos de login inválidos");
                }

                // Buscar por email o por username
                var user = await _userManager.FindByEmailAsync(model.Email);
                if (user == null)
                {
                    user = await _userManager.FindByNameAsync(model.Email);
                }
                
                if (user == null)
                {
                    _logger.LogWarning("Intento de login fallido para: {Email}", model.Email);
                    return ApiError("Credenciales inválidas", 401);
                }

                // Verificar si el usuario está bloqueado
                if (await _userManager.IsLockedOutAsync(user))
                {
                    _logger.LogWarning("Usuario bloqueado intentó iniciar sesión: {Email}", model.Email);
                    return ApiError("La cuenta está bloqueada temporalmente. Intente más tarde.", 401);
                }

                var result = await _signInManager.CheckPasswordSignInAsync(user, model.Password, lockoutOnFailure: true);
                
                if (!result.Succeeded)
                {
                    if (result.IsLockedOut)
                    {
                        return ApiError("La cuenta ha sido bloqueada por demasiados intentos fallidos.", 401);
                    }
                    
                    _logger.LogWarning("Contraseña incorrecta para usuario: {Email}", model.Email);
                    return ApiError("Credenciales inválidas", 401);
                }

                // Obtener roles del usuario
                var roles = await _userManager.GetRolesAsync(user);
                
                // Generar token JWT y refresh token
                var token = GenerateJwtToken(user, roles);
                var refreshToken = await _refreshTokenService.IssueAsync(user.Id);

                _logger.LogInformation("Login exitoso para usuario: {Email}", model.Email);

                return ApiOk(new LoginResponseDto
                {
                    Token = token,
                    RefreshToken = refreshToken.Token,
                    Expiration = DateTime.UtcNow.AddMinutes(GetTokenExpirationMinutes()),
                    User = new UserDto
                    {
                        Id = user.Id,
                        Email = user.Email!,
                        UserName = user.UserName!,
                        Roles = roles.ToList()
                    }
                }, "Login exitoso");
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error en login para: {Email}", model.Email);
                return StatusCode(500, new
                {
                    success = false,
                    message = "Error interno en login",
                    error = ex.Message,
                    innerError = ex.InnerException?.Message,
                    stackTrace = ex.StackTrace?.Substring(0, Math.Min(500, ex.StackTrace?.Length ?? 0))
                });
            }
        }

        /// <summary>
        /// Renueva la sesión: canjea un refresh token válido por un nuevo token JWT y un nuevo refresh token
        /// </summary>
        /// <param name="model">Refresh token recibido en el login o en una renovación anterior</param>
        [HttpPost("refresh")]
        [AllowAnonymous]
        [ProducesResponseType(typeof(ApiResponse<LoginResponseDto>), 200)]
        [ProducesResponseType(typeof(ApiResponse<object>), 400)]
        [ProducesResponseType(typeof(ApiResponse<object>), 401)]
        public async Task<IActionResult> Refresh([FromBody] RefreshTokenRequestDto model)
        {
            if (!ModelState.IsValid)
            {
                return ApiError("El refresh token es requerido");
            }

            var userId = await _refreshTokenService.RedeemAsync(model.RefreshToken);
            if (userId == null)
            {
                return ApiError("Sesión expirada. Inicie sesión nuevamente.", 401);
            }

            var user = await _userManager.FindByIdAsync(userId);
            if (user == null || await _userManager.IsLockedOutAsync(user))
            {
                return ApiError("Sesión expirada. Inicie sesión nuevamente.", 401);
            }

            var roles = await _userManager.GetRolesAsync(user);
            var refreshToken = await _refreshTokenService.IssueAsync(user.Id);

            return ApiOk(new LoginResponseDto
            {
                Token = GenerateJwtToken(user, roles),
                RefreshToken = refreshToken.Token,
                Expiration = DateTime.UtcNow.AddMinutes(GetTokenExpirationMinutes()),
                User = new UserDto
                {
                    Id = user.Id,
                    Email = user.Email!,
                    UserName = user.UserName!,
                    Roles = roles.ToList()
                }
            }, "Sesión renovada");
        }

        /// <summary>
        /// Cierra la sesión móvil revocando el refresh token indicado
        /// </summary>
        /// <param name="model">Refresh token de la sesión que se desea cerrar</param>
        [HttpPost("logout")]
        [AllowAnonymous]
        [ProducesResponseType(typeof(ApiResponse<bool>), 200)]
        public async Task<IActionResult> Logout([FromBody] RefreshTokenRequestDto model)
        {
            await _refreshTokenService.RevokeAsync(model.RefreshToken);
            return ApiOk(true, "Sesión cerrada");
        }

        /// <summary>
        /// Obtiene información del usuario actual autenticado
        /// </summary>
        [HttpGet("me")]
        [ProducesResponseType(typeof(ApiResponse<UserDto>), 200)]
        [ProducesResponseType(typeof(ApiResponse<object>), 401)]
        public async Task<IActionResult> GetCurrentUser()
        {
            var userId = User.FindFirstValue(ClaimTypes.NameIdentifier);
            if (string.IsNullOrEmpty(userId))
            {
                return ApiError("Usuario no autenticado", 401);
            }

            var user = await _userManager.FindByIdAsync(userId);
            if (user == null)
            {
                return ApiError("Usuario no encontrado", 404);
            }

            var roles = await _userManager.GetRolesAsync(user);

            return ApiOk(new UserDto
            {
                Id = user.Id,
                Email = user.Email!,
                UserName = user.UserName!,
                Roles = roles.ToList()
            });
        }

        /// <summary>
        /// Valida si el token actual es válido
        /// </summary>
        [HttpGet("validate")]
        [ProducesResponseType(typeof(ApiResponse<bool>), 200)]
        public IActionResult ValidateToken()
        {
            // Si llegamos aquí, el token es válido (el middleware ya lo validó)
            return ApiOk(true, "Token válido");
        }

        /// <summary>
        /// Cambia la contraseña del usuario actual
        /// </summary>
        [HttpPost("change-password")]
        [ProducesResponseType(typeof(ApiResponse<bool>), 200)]
        [ProducesResponseType(typeof(ApiResponse<object>), 400)]
        public async Task<IActionResult> ChangePassword([FromBody] ChangePasswordDto model)
        {
            if (!ModelState.IsValid)
            {
                return ApiError("Datos inválidos");
            }

            var userId = User.FindFirstValue(ClaimTypes.NameIdentifier);
            var user = await _userManager.FindByIdAsync(userId!);
            
            if (user == null)
            {
                return ApiError("Usuario no encontrado", 404);
            }

            var result = await _userManager.ChangePasswordAsync(user, model.CurrentPassword, model.NewPassword);

            if (!result.Succeeded)
            {
                var errors = string.Join(", ", result.Errors.Select(e => e.Description));
                return ApiError($"Error al cambiar contraseña: {errors}");
            }

            // Al cambiar la contraseña, el resto de dispositivos deben iniciar sesión de nuevo
            await _refreshTokenService.RevokeAllAsync(user.Id);

            _logger.LogInformation("Contraseña cambiada para usuario: {Email}", user.Email);
            return ApiOk(true, "Contraseña actualizada exitosamente");
        }

        /// <summary>
        /// Verifica si el registro público está habilitado
        /// </summary>
        [HttpGet("registration-status")]
        [AllowAnonymous]
        [ProducesResponseType(typeof(ApiResponse<RegistrationStatusDto>), 200)]
        public IActionResult GetRegistrationStatus()
        {
            var isEnabled = _configuration.GetValue<bool>("AppSettings:EnablePublicRegistration");
            return ApiOk(new RegistrationStatusDto
            {
                IsEnabled = isEnabled,
                Message = isEnabled ? null : "El registro público está deshabilitado actualmente."
            });
        }

        /// <summary>
        /// Envía un código de verificación al email proporcionado.
        /// Necesario antes de registrarse para validar que el email existe.
        /// </summary>
        [HttpPost("send-verification-code")]
        [AllowAnonymous]
        [ProducesResponseType(typeof(ApiResponse<bool>), 200)]
        [ProducesResponseType(typeof(ApiResponse<object>), 400)]
        public async Task<IActionResult> SendVerificationCode([FromBody] SendVerificationCodeDto model)
        {
            if (!ModelState.IsValid)
                return ApiError("Email inválido");

            // Verificar que no exista ya una cuenta con ese email
            var existingUser = await _userManager.FindByEmailAsync(model.Email);
            if (existingUser != null)
                return ApiError("Ya existe una cuenta con ese correo electrónico.");

            // Rate limiting
            if (_emailVerificationService.HasPendingCode(model.Email))
                return ApiError("Ya se envió un código. Espere al menos 60 segundos antes de solicitar otro.");

            var code = _emailVerificationService.GenerateCode(model.Email);

            try
            {
                var body = $@"
<!DOCTYPE html>
<html>
<body style='font-family: Arial, sans-serif; margin: 0; padding: 0; background-color: #f5f5f5;'>
    <div style='max-width: 500px; margin: 20px auto; background: white; border-radius: 12px; overflow: hidden; box-shadow: 0 2px 8px rgba(0,0,0,0.1);'>
        <div style='background: linear-gradient(135deg, #0d6efd, #0a58ca); padding: 25px; text-align: center;'>
            <h1 style='color: white; margin: 0; font-size: 20px;'>🔐 Código de Verificación</h1>
        </div>
        <div style='padding: 30px; text-align: center;'>
            <p style='color: #333; font-size: 16px;'>Tu código de verificación es:</p>
            <div style='background: #f0f4f8; border-radius: 10px; padding: 20px; margin: 20px 0;'>
                <span style='font-size: 36px; font-weight: bold; letter-spacing: 8px; color: #0d6efd;'>{code}</span>
            </div>
            <p style='color: #666; font-size: 14px;'>Este código expira en 10 minutos.</p>
        </div>
        <div style='background: #f8f9fa; padding: 15px; text-align: center; border-top: 1px solid #e9ecef;'>
            <p style='color: #6c757d; font-size: 12px; margin: 0;'>Farmacia Solidaria Cristiana</p>
        </div>
    </div>
</body>
</html>";

                await _emailService.SendEmailAsync(model.Email, "Código de Verificación - Farmacia Solidaria Cristiana", body);
                _logger.LogInformation("Código de verificación enviado a {Email}", model.Email);
                return ApiOk(true, "Código de verificación enviado a tu correo electrónico.");
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error enviando código de verificación a {Email}", model.Email);
                return ApiError("No se pudo enviar el código. Verifica que el correo electrónico sea válido y real.");
            }
        }

        /// <summary>
        /// Registra un nuevo usuario público (ViewerPublic)
        /// </summary>
        [HttpPost("register")]
        [AllowAnonymous]
        [ProducesResponseType(typeof(ApiResponse<bool>), 200)]
        [ProducesResponseType(typeof(ApiResponse<object>), 400)]
        public async Task<IActionResult> Register([FromBody] RegisterRequestDto model)
        {
            // Verificar si el registro está habilitado
            var isEnabled = _configuration.GetValue<bool>("AppSettings:EnablePublicRegistration");
            if (!isEnabled)
            {
                return ApiError("El registro público está deshabilitado actualmente.");
            }

            if (!ModelState.IsValid)
            {
                var errors = ModelState.Values.SelectMany(v => v.Errors).Select(e => e.ErrorMessage);
                return ApiError(string.Join(", ", errors));
            }

            // Verificar si el usuario ya existe
            var existingUser = await _userManager.FindByEmailAsync(model.Email);
            if (existingUser != null)
            {
                return ApiError("Ya existe una cuenta con ese correo electrónico.");
            }

            existingUser = await _userManager.FindByNameAsync(model.UserName);
            if (existingUser != null)
            {
                return ApiError("El nombre de usuario ya está en uso.");
            }

            // Verificar código de verificación de email
            if (!_emailVerificationService.ValidateCode(model.Email, model.VerificationCode))
            {
                return ApiError("Código de verificación inválido o expirado. Solicita un nuevo código.");
            }

            var user = new IdentityUser
            {
                UserName = model.UserName,
                Email = model.Email,
                EmailConfirmed = true // El email ya fue verificado con código
            };

            var result = await _userManager.CreateAsync(user, model.Password);

            if (result.Succeeded)
            {
                // Agregar rol ViewerPublic (paciente/público)
                await _userManager.AddToRoleAsync(user, "ViewerPublic");

                _logger.LogInformation("Nuevo usuario registrado vía API: {Username}", model.UserName);

                return ApiOk(true, "¡Registro exitoso! Ya puedes iniciar sesión.");
            }

            var createErrors = string.Join(", ", result.Errors.Select(e => e.Description));
            return ApiError($"Error al crear la cuenta: {createErrors}");
        }

        /// <summary>
        /// Solicita el envío de un email para restablecer la contraseña
        /// </summary>
        [HttpPost("forgot-password")]
        [AllowAnonymous]
        [ProducesResponseType(typeof(ApiResponse<bool>), 200)]
        [ProducesResponseType(typeof(ApiResponse<object>), 400)]
        public async Task<IActionResult> ForgotPassword([FromBody] ForgotPasswordRequestDto model)
        {
            if (!ModelState.IsValid)
            {
                return ApiError("Datos inválidos");
            }

            // Buscar usuario por email o nombre de usuario
            var user = await _userManager.FindByEmailAsync(model.EmailOrUserName);
            if (user == null)
            {
                user = await _userManager.FindByNameAsync(model.EmailOrUserName);
            }

            // Por seguridad, siempre devolvemos éxito aunque el usuario no exista
            if (user == null || string.IsNullOrEmpty(user.Email))
            {
                _logger.LogWarning("Solicitud de recuperación para usuario inexistente: {User}", model.EmailOrUserName);
                return ApiOk(true, "Si el usuario existe, recibirá un correo con instrucciones para restablecer su contraseña.");
            }

            try
            {
                // Generar token de recuperación
                var token = await _userManager.GeneratePasswordResetTokenAsync(user);
                
                // Construir URL de recuperación (apunta a la web MVC)
                var siteUrl = _configuration.GetValue<string>("AppSettings:SiteUrl") ?? "http://localhost:5003";
                var callbackUrl = $"{siteUrl}/Account/ResetPassword?userId={user.Id}&token={Uri.EscapeDataString(token)}";

                // Obtener el servicio de email
                var emailService = HttpContext.RequestServices.GetService<FarmaciaSolidariaCristiana.Services.IEmailService>();
                if (emailService != null)
                {
                    await emailService.SendPasswordResetEmailAsync(user.Email, callbackUrl);
                    _logger.LogInformation("Email de recuperación enviado a: {Email}", user.Email);
                }
                else
                {
                    _logger.LogWarning("Servicio de email no disponible para recuperación");
                }

                return ApiOk(true, "Si el usuario existe, recibirá un correo con instrucciones para restablecer su contraseña.");
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error enviando email de recuperación a: {Email}", user.Email);
                return ApiError("Error al enviar el correo. Inténtelo más tarde.");
            }
        }

        #region Private Methods

        private string GenerateJwtToken(IdentityUser user, IList<string> roles)
        {
            var jwtSettings = _configuration.GetSection("JwtSettings");
            var secretKey = jwtSettings["SecretKey"] ?? throw new InvalidOperationException("JWT SecretKey no configurada");
            var issuer = jwtSettings["Issuer"] ?? "FarmaciaSolidariaCristiana";
            var audience = jwtSettings["Audience"] ?? "FarmaciaSolidariaCristianaApi";

            var key = new SymmetricSecurityKey(Encoding.UTF8.GetBytes(secretKey));
            var credentials = new SigningCredentials(key, SecurityAlgorithms.HmacSha256);

            var claims = new List<Claim>
            {
                new Claim(ClaimTypes.NameIdentifier, user.Id),
                new Claim(ClaimTypes.Email, user.Email!),
                new Claim(ClaimTypes.Name, user.UserName!),
                new Claim(JwtRegisteredClaimNames.Jti, Guid.NewGuid().ToString()),
                new Claim(JwtRegisteredClaimNames.Iat, DateTimeOffset.UtcNow.ToUnixTimeSeconds().ToString(), ClaimValueTypes.Integer64)
            };

            // Agregar roles como claims
            foreach (var role in roles)
            {
                claims.Add(new Claim(ClaimTypes.Role, role));
            }

            var tokenDescriptor = new SecurityTokenDescriptor
            {
                Subject = new ClaimsIdentity(claims),
                Expires = DateTime.UtcNow.AddMinutes(GetTokenExpirationMinutes()),
                Issuer = issuer,
                Audience = audience,
                SigningCredentials = credentials
            };

            var tokenHandler = new JwtSecurityTokenHandler();
            var token = tokenHandler.CreateToken(tokenDescriptor);
            
            return tokenHandler.WriteToken(token);
        }

        private int GetTokenExpirationMinutes()
        {
            var expirationStr = _configuration.GetSection("JwtSettings")["ExpirationMinutes"];
            return int.TryParse(expirationStr, out var expiration) ? expiration : 480; // Default: 8 horas
        }

        #endregion

        /// <summary>
        /// Endpoint de prueba para verificar que la API funciona
        /// </summary>
        [HttpGet("ping")]
        [AllowAnonymous]
        public IActionResult Ping()
        {
            try
            {
                // Obtener info de configuración (sin datos sensibles)
                var connectionString = _configuration.GetConnectionString("DefaultConnection") ?? "No configurado";
                var hasSomeeInConnection = connectionString.Contains("somee", StringComparison.OrdinalIgnoreCase);
                var hasLocalIpInConnection = connectionString.Contains("192.168");
                
                return Ok(new { 
                    success = true, 
                    message = "API funcionando", 
                    timestamp = DateTime.UtcNow,
                    environment = Environment.GetEnvironmentVariable("ASPNETCORE_ENVIRONMENT") ?? "Production",
                    configInfo = new {
                        hasSomeeConnection = hasSomeeInConnection,
                        hasLocalConnection = hasLocalIpInConnection,
                        jwtConfigured = !string.IsNullOrEmpty(_configuration["JwtSettings:SecretKey"])
                    }
                });
            }
            catch (Exception ex)
            {
                return StatusCode(500, new { 
                    success = false, 
                    error = ex.Message,
                    stackTrace = ex.StackTrace
                });
            }
        }

        /// <summary>
        /// Endpoint de prueba para verificar conexión a base de datos
        /// </summary>
        [HttpGet("db-test")]
        [AllowAnonymous]
        public async Task<IActionResult> DbTest()
        {
            try
            {
                // Intentar buscar un usuario para verificar conexión a BD
                var testUser = await _userManager.FindByEmailAsync("test@test.com");
                return Ok(new { 
                    success = true, 
                    message = "Conexión a BD exitosa",
                    userFound = testUser != null
                });
            }
            catch (Exception ex)
            {
                return StatusCode(500, new { 
                    success = false, 
                    message = "Error de conexión a BD",
                    error = ex.Message,
                    innerError = ex.InnerException?.Message
                });
            }
        }
    }
}
